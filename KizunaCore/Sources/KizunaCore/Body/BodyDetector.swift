import CoreGraphics
import CoreVideo
import ImageIO
import Vision
import simd

/// Finds the arms and hands in a picture with Apple's Vision. Takes tens of milliseconds, so not on the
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
        /// The picture is delivered on its side.
        var isTurned = false
    }
    private let pose2D = VNDetectHumanBodyPoseRequest()

    private let handPose = VNDetectHumanHandPoseRequest()
    private var leftFitter = HandFitter()
    private var rightFitter = HandFitter()

    public init() { handPose.maximumHandCount = 2 }

    /// `image` as ARKit's front camera delivers it: turned a quarter when the phone is upright, and
    /// mirrored. In it the left arm looks like a right one. Vision's 3D request refuses the mirrored
    /// orientations that would undo this, so the joints are put right afterwards.
    public func joints(in image: CVPixelBuffer, upEdge: ScreenEdge, hands: Bool = false) throws -> BodyJoints {
        let orientation: CGImagePropertyOrientation =
            switch upEdge {
            case .top: .right
            case .right: .up
            case .bottom: .left
            case .left: .down
            }
        return try joints(
            VNImageRequestHandler(cvPixelBuffer: image, orientation: orientation),
            Shape(upEdge: upEdge, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image),
                isTurned: upEdge == .top || upEdge == .bottom),
            isMirrored: true, hands: hands)
    }

    /// An upright photo, as if the phone had taken it standing upright.
    public func joints(in photo: CGImage, hands: Bool = false) throws -> BodyJoints {
        try joints(VNImageRequestHandler(cgImage: photo), Shape(upEdge: .top, width: photo.width, height: photo.height),
            isMirrored: false, hands: hands)
    }

    private func joints(_ handler: VNImageRequestHandler, _ shape: Shape, isMirrored: Bool, hands: Bool) throws -> BodyJoints {
        if shape != self.shape { pose3D = VNDetectHumanBodyPose3DRequest() }
        self.shape = shape
        do {
            try handler.perform(hands ? [pose3D, pose2D, handPose] : [pose3D, pose2D])
        } catch {
            // Start afresh rather than fail forever.
            self.shape = nil
            throw error
        }
        let person = arms(shape)
        var joints = person.joints
        if hands { addHands(to: &joints, wrists: person.wrists, shape) }
        return isMirrored ? joints.mirrored(shape.upEdge) : joints
    }

    /// The arms, and where the wrists are in the picture (0–1).
    private func arms(_ shape: Shape) -> (joints: BodyJoints, wrists: [SIMD2<Double>?]) {
        let nobody = (BodyJoints(), [SIMD2<Double>?](repeating: nil, count: 2))
        guard let body = pose3D.results?.first else { return nobody }

        // `cameraRelativePosition` leaves out the camera's rotation, so apply the matrix here. With
        // it, x = right in the picture, y = up and z = toward the camera: projecting these axes
        // reproduces Vision's own picture coordinates exactly.
        let camera = body.cameraOriginMatrix
        func inPicture(_ name: VNHumanBodyPose3DObservation.JointName) -> SIMD2<Double>? {
            (try? body.pointInImage(name)).map { SIMD2($0.x, $0.y) }
        }
        guard let l = inPicture(.leftShoulder), let r = inPicture(.rightShoulder) else { return nobody }
        let shoulderWidth = simd_length(l - r)

        func distance(_ person: VNHumanBodyPoseObservation) -> Double {
            func off(_ name: VNHumanBodyPoseObservation.JointName, _ from: SIMD2<Double>) -> Double {
                guard let p = try? person.recognizedPoint(name), p.confidence > 0 else { return 1 }
                return simd_length(SIMD2(p.x, p.y) - from)
            }
            return off(.leftShoulder, l) + off(.rightShoulder, r)
        }
        // Someone else may be in the background.
        guard let person = pose2D.results?.min(by: { distance($0) < distance($1) }) else { return nobody }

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
        let wrists = [VNHumanBodyPoseObservation.JointName.leftWrist, .rightWrist].map { name -> SIMD2<Double>? in
            guard let p = try? person.recognizedPoint(name), p.confidence >= Self.minConfidence else { return nil }
            return SIMD2(p.x, p.y)
        }
        return (joints, wrists)
    }

    private static let handJoints: [VNHumanHandPoseObservation.JointName] = [
        .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip, .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip, .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    private func addHands(to joints: inout BodyJoints, wrists: [SIMD2<Double>?], _ shape: Shape) {
        // The size of the upright picture: distances need square units.
        let isTurned = shape.isTurned
        let size = SIMD2(Double(isTurned ? shape.height : shape.width), Double(isTurned ? shape.width : shape.height))
        let unit = size / size.max()
        var left: [HandFitter.Point]?, right: [HandFitter.Point]?
        for hand in handPose.results ?? [] {
            guard let all = try? hand.recognizedPoints(.all), let wrist = all[.wrist] else { continue }
            let at = SIMD2(wrist.x, wrist.y)
            // The arm it hangs on is a better sign of its side than its shape.
            let near = wrists.map { $0.map { simd_length(($0 - at) * unit) } ?? .infinity }
            var isLeft = hand.chirality == .left
            if near.min()! < 0.12, near[0] != near[1] { isLeft = near[0] < near[1] }
            if (isLeft ? left : right) != nil { isLeft.toggle() }
            let points = Self.handJoints.map { name in
                let p = all[name]
                return HandFitter.Point(
                    position: SIMD2(p?.x ?? 0, p?.y ?? 0) * unit,
                    confidence: p.map { $0.confidence >= Self.minConfidence ? Double($0.confidence) : 0 } ?? 0)
            }
            if isLeft { left = points } else { right = points }
        }
        let toPicture = shape.upEdge.fromPicture.transpose
        func fit(
            _ fitter: inout HandFitter, _ points: [HandFitter.Point]?, isLeft: Bool, _ elbow: Vec3?, _ wrist: Vec3?
        ) -> HandPose? {
            let forearm = elbow.flatMap { e in wrist.map { toPicture * ($0 - e) } }.flatMap { simd_length($0) > 0.05 ? $0 : nil }
            guard var pose = fitter.fit(points ?? [], isLeft: isLeft, forearm: forearm)?.pose else { return nil }
            pose.rotation = shape.upEdge.fromPicture * pose.rotation
            return pose
        }
        joints.leftHand = fit(&leftFitter, left, isLeft: true, joints.leftElbow, joints.leftWrist)
        joints.rightHand = fit(&rightFitter, right, isLeft: false, joints.rightElbow, joints.rightWrist)
    }
}
