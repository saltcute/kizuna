import CoreGraphics
import CoreVideo
import ImageIO
import Vision
import simd

/// Finds the arms in a picture with Apple's Vision. Takes tens of milliseconds, so not on the
/// engine's queue. Use it from one queue at a time.
///
/// Two requests, because each lacks something: the 3D one always answers with a whole body and makes
/// up what it can't see, and the 2D one knows what it can see.
public final class BodyDetector {
    /// Joints that are out of view get exactly 0, visible ones 0.1 and up.
    private static let minConfidence: Float = 0.1
    /// How far apart the two requests may place a joint, in shoulder widths, before it counts as unseen.
    private static let maxDisagreement = 0.6

    /// Follows a body from picture to picture, so it is kept. But it can't take a picture of another
    /// shape than its first one, as when the phone is turned: from then on it fails every time.
    private var pose3D = VNDetectHumanBodyPose3DRequest()
    private var shape: Shape?

    private struct Shape: Equatable {
        var upEdge: ScreenEdge
        var width, height: Int
    }
    private let pose2D = VNDetectHumanBodyPoseRequest()

    public init() {}

    /// `image` as ARKit's front camera delivers it: turned a quarter when the phone is upright, and
    /// mirrored. In it the left arm looks like a right one. Vision's 3D request refuses the mirrored
    /// orientations that would undo this, so the joints are put right afterwards.
    public func joints(in image: CVPixelBuffer, upEdge: ScreenEdge) throws -> BodyJoints {
        let orientation: CGImagePropertyOrientation =
            switch upEdge {
            case .top: .right
            case .right: .up
            case .bottom: .left
            case .left: .down
            }
        return try joints(
            VNImageRequestHandler(cvPixelBuffer: image, orientation: orientation),
            Shape(upEdge: upEdge, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image)),
            isMirrored: true)
    }

    /// An upright photo, as if the phone had taken it standing upright.
    public func joints(in photo: CGImage) throws -> BodyJoints {
        try joints(VNImageRequestHandler(cgImage: photo), Shape(upEdge: .top, width: photo.width, height: photo.height),
            isMirrored: false)
    }

    private func joints(_ handler: VNImageRequestHandler, _ shape: Shape, isMirrored: Bool) throws -> BodyJoints {
        if shape != self.shape { pose3D = VNDetectHumanBodyPose3DRequest() }
        self.shape = shape
        do {
            try handler.perform([pose3D, pose2D])
        } catch {
            // Start afresh rather than fail forever.
            self.shape = nil
            throw error
        }
        guard let body = pose3D.results?.first else { return BodyJoints() }

        // `cameraRelativePosition` leaves out the camera's rotation, so apply the matrix here. With
        // it, x = right in the picture, y = up and z = toward the camera: projecting these axes
        // reproduces Vision's own picture coordinates exactly.
        let camera = body.cameraOriginMatrix
        func inPicture(_ name: VNHumanBodyPose3DObservation.JointName) -> SIMD2<Double>? {
            (try? body.pointInImage(name)).map { SIMD2($0.x, $0.y) }
        }
        guard let l = inPicture(.leftShoulder), let r = inPicture(.rightShoulder) else { return BodyJoints() }
        let shoulderWidth = simd_length(l - r)

        func distance(_ person: VNHumanBodyPoseObservation) -> Double {
            func off(_ name: VNHumanBodyPoseObservation.JointName, _ from: SIMD2<Double>) -> Double {
                guard let p = try? person.recognizedPoint(name), p.confidence > 0 else { return 1 }
                return simd_length(SIMD2(p.x, p.y) - from)
            }
            return off(.leftShoulder, l) + off(.rightShoulder, r)
        }
        // Someone else may be in the background.
        guard let person = pose2D.results?.min(by: { distance($0) < distance($1) }) else { return BodyJoints() }

        func joint(
            _ name: VNHumanBodyPose3DObservation.JointName, _ flat: VNHumanBodyPoseObservation.JointName
        ) -> Vec3? {
            guard let seen = try? person.recognizedPoint(flat), seen.confidence >= Self.minConfidence,
                let p = inPicture(name),
                simd_length(SIMD2(seen.x, seen.y) - p) <= Self.maxDisagreement * shoulderWidth,
                let position = try? body.recognizedPoint(name).position
            else { return nil }
            let c = camera * position.columns.3
            return shape.upEdge.canonical(Vec3(Double(c.x), Double(c.y), Double(c.z)))
        }
        let joints = BodyJoints(
            leftShoulder: joint(.leftShoulder, .leftShoulder), leftElbow: joint(.leftElbow, .leftElbow),
            leftWrist: joint(.leftWrist, .leftWrist), rightShoulder: joint(.rightShoulder, .rightShoulder),
            rightElbow: joint(.rightElbow, .rightElbow), rightWrist: joint(.rightWrist, .rightWrist))
        return isMirrored ? joints.mirrored(shape.upEdge) : joints
    }
}
