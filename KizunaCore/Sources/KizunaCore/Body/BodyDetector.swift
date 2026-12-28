import CoreGraphics
import CoreVideo
import Foundation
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

        /// Scales 0–1 picture coordinates to square units.
        var unit: SIMD2<Double> {
            let size = SIMD2(Double(isTurned ? height : width), Double(isTurned ? width : height))
            return size / size.max()
        }

        /// From an upright point (square units from the middle) to 0–1 from the top left of the picture
        /// as delivered. Its longer side is the width.
        func delivered(_ p: SIMD2<Double>) -> SIMD2<Double> {
            let c = upEdge.upright.transpose * Vec3(p.x, p.y, 0)
            return SIMD2(0.5 - c.y, 0.5 - c.x * Double(width) / Double(height))
        }
    }
    private let pose2D = VNDetectHumanBodyPoseRequest()

    private let handPose = VNDetectHumanHandPoseRequest()
    private var leftFitter = HandFitter()
    private var rightFitter = HandFitter()

    /// Some phones run the 3D request without an error and never find anybody.
    private var has3D = false
    /// Pictures with a person in which the 3D request found nobody, in a row.
    private var misses = 0
    /// Whether the 3D request works on this phone; nil until that is clear.
    public var finds3D: Bool? { has3D ? true : misses >= 30 ? false : nil }
    private var flatArms = FlatArms()
    private var leftDepth = DepthArms()
    private var rightDepth = DepthArms()
    private let uses3D: Bool

    /// - Parameter uses3D: false works like a phone without the 3D request, for comparison.
    public init(uses3D: Bool = true) {
        self.uses3D = uses3D
        handPose.maximumHandCount = 2
    }

    /// Stops wasting time on it, but tries again now and then.
    private var tries3D: Bool { uses3D && (has3D || misses < 30 || misses % 60 == 0) }

    /// `image` as ARKit's front camera delivers it: turned a quarter when the phone is upright, and
    /// mirrored. In it the left arm looks like a right one. Vision's 3D request refuses the mirrored
    /// orientations that would undo this, so the joints are put right afterwards.
    public func joints(in image: CVPixelBuffer, upEdge: ScreenEdge, hands: Bool = false, depth: DepthPicture? = nil) throws -> BodyJoints {
        let orientation: CGImagePropertyOrientation =
            switch upEdge {
            case .top: .right
            case .right: .up
            case .bottom: .left
            case .left: .down
            }
        let shape = Shape(upEdge: upEdge, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image),
                isTurned: upEdge == .top || upEdge == .bottom)
        var found = try joints(
            VNImageRequestHandler(cvPixelBuffer: image, orientation: orientation), shape, isMirrored: true, hands: hands, depth: depth)
        found.chest = depth.flatMap { chest($0, shape) }
        return found
    }

    /// An upright photo, as if the phone had taken it standing upright.
    public func joints(in photo: CGImage, hands: Bool = false) throws -> BodyJoints {
        try joints(VNImageRequestHandler(cgImage: photo), Shape(upEdge: .top, width: photo.width, height: photo.height),
            isMirrored: false, hands: hands, depth: nil)
    }

    private func joints(
        _ handler: VNImageRequestHandler, _ shape: Shape, isMirrored: Bool, hands: Bool, depth: DepthPicture?
    ) throws -> BodyJoints {
        if shape != self.shape { pose3D = VNDetectHumanBodyPose3DRequest() }
        self.shape = shape
        do {
            try handler.perform((tries3D ? [pose3D] : []) + [pose2D] + (hands ? [handPose] : []))
        } catch {
            // Start afresh rather than fail forever.
            self.shape = nil
            throw error
        }
        let person = arms(shape)
        var joints = person.joints
        if let depth, let seen = person.person { place(&joints, seen, depth, shape) }
        if hands { addHands(to: &joints, wrists: person.wrists, shape, focal: depth?.focal) }
        return isMirrored ? joints.mirrored(shape.upEdge) : joints
    }

    private struct Arms {
        var joints: BodyJoints
        /// Where the wrists are in the picture (0–1), left first.
        var wrists: [SIMD2<Double>?]
        var person: VNHumanBodyPoseObservation?
    }

    /// Corrects the elbows' and wrists' distance with the depth camera.
    private func place(_ joints: inout BodyJoints, _ person: VNHumanBodyPoseObservation, _ depth: DepthPicture, _ shape: Shape) {
        func sight(_ name: VNHumanBodyPoseObservation.JointName) -> DepthArms.Sight? {
            guard let q = seen(name, of: person) else { return nil }
            let p = (q - SIMD2(0.5, 0.5)) * shape.unit
            return DepthArms.Sight(ray: p / depth.focal, distance: depth.distance(at: shape.delivered(p)))
        }
        let to = shape.upEdge.fromPicture
        func bone(_ a: Vec3?, _ b: Vec3?) -> Vec3? { a.flatMap { a in b.map { to.transpose * ($0 - a) } } }
        func arm(
            _ shoulder: WritableKeyPath<BodyJoints, Vec3?>, _ elbow: WritableKeyPath<BodyJoints, Vec3?>,
            _ wrist: WritableKeyPath<BodyJoints, Vec3?>, _ names: [VNHumanBodyPoseObservation.JointName],
            _ solver: inout DepthArms
        ) {
            guard let s = joints[keyPath: shoulder], let e = joints[keyPath: elbow] else { return }
            let w = joints[keyPath: wrist]
            let bones = solver.bones(
                sight(names[0]), sight(names[1]), w == nil ? nil : sight(names[2]), guess: (bone(s, e), bone(e, w)),
                at: ProcessInfo.processInfo.systemUptime)
            guard let upper = bones.upper else { return }
            // The shoulders stay where they are, since the torso's turn is better known without depth.
            joints[keyPath: elbow] = s + to * upper
            if let w { joints[keyPath: wrist] = s + to * upper + (bones.fore.map { to * $0 } ?? w - e) }
        }
        arm(\.leftShoulder, \.leftElbow, \.leftWrist, [.leftShoulder, .leftElbow, .leftWrist], &leftDepth)
        arm(\.rightShoulder, \.rightElbow, \.rightWrist, [.rightShoulder, .rightElbow, .rightWrist], &rightDepth)
    }

    private func arms(_ shape: Shape) -> Arms {
        let nobody = Arms(joints: BodyJoints(), wrists: [nil, nil])
        guard let body = pose3D.results?.first else {
            guard !has3D else { return nobody }
            guard let person = flat(shape) else { return nobody }
            // Someone who is barely in the picture proves nothing.
            let j = person.joints
            if j.leftShoulder != nil, j.rightShoulder != nil, j.leftElbow != nil || j.rightElbow != nil { misses += 1 }
            return person
        }
        has3D = true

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
        return Arms(joints: joints, wrists: wrists(of: person), person: person)
    }

    /// Where the shoulders of the nearest person really are, canonical phone frame.
    private func chest(_ depth: DepthPicture, _ shape: Shape) -> Vec3? {
        var best: (l: SIMD2<Double>, r: SIMD2<Double>, width: Double)?
        for person in pose2D.results ?? [] {
            guard let l = seen(.leftShoulder, of: person), let r = seen(.rightShoulder, of: person) else { continue }
            let width = simd_length((l - r) * shape.unit)
            if width > best?.width ?? 0.05 { best = (l, r, width) }
        }
        guard let best else { return nil }
        // From the picture's middle, square units with the longer side 1.
        let middle = SIMD2(0.5, 0.5)
        let l = (best.l - middle) * shape.unit, r = (best.r - middle) * shape.unit
        // On the chest below the collarbones, away from the shoulders' edges and the chin.
        let down = SIMD2(0, -0.15 * best.width)
        func distance(_ share: Double) -> Double? {
            let p = l + (r - l) * share + down
            return depth.distance(at: shape.delivered(p))
        }
        guard let a = distance(0.2), let b = distance(0.8), abs(a - b) < 0.3 else { return nil }
        let z = (a + b) / 2, centre = (l + r) / 2 * z / depth.focal
        // The picture is mirrored like ARKit's world, so only the depth changes its sign.
        return shape.upEdge.upright.transpose * Vec3(centre.x, centre.y, z)
    }

    private func wrists(of person: VNHumanBodyPoseObservation) -> [SIMD2<Double>?] {
        [.leftWrist, .rightWrist].map { seen($0, of: person) }
    }

    private func seen(_ name: VNHumanBodyPoseObservation.JointName, of person: VNHumanBodyPoseObservation) -> SIMD2<Double>? {
        guard let p = try? person.recognizedPoint(name), p.confidence >= Self.minConfidence else { return nil }
        return SIMD2(p.x, p.y)
    }

    /// The arms of the nearest person, from the 2D request alone.
    private func flat(_ shape: Shape) -> Arms? {
        func width(_ person: VNHumanBodyPoseObservation) -> Double {
            guard let l = seen(.leftShoulder, of: person), let r = seen(.rightShoulder, of: person) else { return 0 }
            return simd_length((l - r) * shape.unit)
        }
        guard let person = pose2D.results?.max(by: { width($0) < width($1) }) else { return nil }
        func at(_ name: VNHumanBodyPoseObservation.JointName) -> SIMD2<Double>? { seen(name, of: person).map { $0 * shape.unit } }
        var joints = flatArms.joints(FlatArms.Points(
            leftShoulder: at(.leftShoulder), leftElbow: at(.leftElbow), leftWrist: at(.leftWrist),
            rightShoulder: at(.rightShoulder), rightElbow: at(.rightElbow), rightWrist: at(.rightWrist)))
        for key in [\BodyJoints.leftShoulder, \.leftElbow, \.leftWrist, \.rightShoulder, \.rightElbow, \.rightWrist] {
            joints[keyPath: key] = joints[keyPath: key].map(shape.upEdge.canonical)
        }
        return Arms(joints: joints, wrists: wrists(of: person), person: person)
    }

    private static let handJoints: [VNHumanHandPoseObservation.JointName] = [
        .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip, .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip, .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    private func addHands(to joints: inout BodyJoints, wrists: [SIMD2<Double>?], _ shape: Shape, focal: Double?) {
        let unit = shape.unit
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
            // The fitter takes the hand to be straight ahead of the camera. One near the picture's edge is
            // seen from the side instead, up to about 30°.
            var aim = Quat.identity
            if let focal, let wrist = points?.first?.position {
                let ray = (wrist - unit / 2) / focal
                aim = simd_quaternion(Vec3(0, 0, -1), simd_normalize(Vec3(ray.x, ray.y, -1)))
            }
            guard var pose = fitter.fit(points ?? [], isLeft: isLeft, forearm: forearm.map { aim.conjugate.act($0) })?.pose
            else { return nil }
            pose.rotation = shape.upEdge.fromPicture * Mat3(aim) * pose.rotation
            return pose
        }
        joints.leftHand = fit(&leftFitter, left, isLeft: true, joints.leftElbow, joints.leftWrist)
        joints.rightHand = fit(&rightFitter, right, isLeft: false, joints.rightElbow, joints.rightWrist)
    }
}
