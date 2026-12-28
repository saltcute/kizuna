import Foundation
import simd

/// The torso's turn and both arms, as rotations from a T-pose in the user frame.
public struct UpperBody: Equatable, Sendable {
    public struct Arm: Equatable, Sendable {
        /// In the room, not relative to the torso.
        public var upper: Quat
        /// Relative to the upper arm.
        public var elbow: Quat
        /// False while the arm is out of view and resting.
        public var isTracked: Bool
    }

    /// Degrees; positive = toward the user's left.
    public var torsoTurn: Double
    public var left: Arm
    public var right: Arm
}

/// Turns joint positions, which arrive now and then, into rotations for every frame. What the camera
/// can't see eases into a resting pose with the arms down.
public struct UpperBodySolver: Sendable {
    /// Keep the last pose this long after a joint disappears: longer than a slow phone needs per
    /// detection, or the arms would sag in between.
    static let hold: TimeInterval = 0.5
    /// A torso can't turn further while sitting, so more is a wrong detection.
    static let maxTurn = 60.0

    private struct Track {
        var target: Quat
        var value: Quat
        var seen: TimeInterval = -.infinity

        init(_ q: Quat) { (target, value) = (q, q) }

        func isLive(_ now: TimeInterval) -> Bool { now - seen <= UpperBodySolver.hold }

        /// Smooths jitter while still, and follows fast movement closely.
        mutating func follow(rest: Quat, now: TimeInterval, dt: TimeInterval) {
            let live = isLive(now)
            let goal = live ? target : rest
            let speed = min(1, value.angle(to: goal) * radiansToDegrees / 30)
            let seconds = live ? 0.18 - 0.13 * speed : 0.35
            value = simd_slerp(value, goal, 1 - exp(-dt / seconds)).normalized
        }
    }

    private struct ArmTrack {
        /// +1 for the left arm: a T-pose points it along the user's left, +x.
        let side: Double
        var upper: Track
        var elbow: Track

        init(side: Double) {
            self.side = side
            upper = Track(Self.restUpper(side))
            elbow = Track(Self.restElbow(side))
        }

        /// Hanging down, a little away from the body.
        static func restUpper(_ side: Double) -> Quat {
            UpperBodySolver.upperArm(side: side, along: simd_normalize(Vec3(0.2 * side, -1, 0)), bend: nil)
        }

        static func restElbow(_ side: Double) -> Quat { Quat(angle: -side * 15 * degreesToRadians, axis: Vec3(0, 1, 0)) }

        mutating func push(_ shoulder: Vec3?, _ elbowJoint: Vec3?, _ wrist: Vec3?, now: TimeInterval) {
            guard let shoulder, let elbowJoint, simd_length(elbowJoint - shoulder) > 0.05 else { return }
            let along = simd_normalize(elbowJoint - shoulder)
            let forearm = wrist.flatMap { simd_length($0 - elbowJoint) > 0.05 ? simd_normalize($0 - elbowJoint) : nil }
            upper.target = UpperBodySolver.upperArm(side: side, along: along, bend: forearm)
            upper.seen = now
            if let forearm {
                // In the upper arm's own axes, where the arm lies along ±x.
                elbow.target = simd_quaternion(Vec3(side, 0, 0), upper.target.conjugate.act(forearm))
                elbow.seen = now
            }
        }

        mutating func follow(turn: Quat, now: TimeInterval, dt: TimeInterval) -> UpperBody.Arm {
            upper.follow(rest: turn * Self.restUpper(side), now: now, dt: dt)
            elbow.follow(rest: Self.restElbow(side), now: now, dt: dt)
            return UpperBody.Arm(upper: upper.value, elbow: elbow.value, isTracked: upper.isLive(now))
        }
    }

    private var turn = Track(.identity)
    private var left = ArmTrack(side: 1)
    private var right = ArmTrack(side: -1)
    private var last: TimeInterval?

    public init() {}

    /// `r`: phone frame → user frame, from the calibration.
    public mutating func push(_ joints: BodyJoints, r: Mat3, at now: TimeInterval) {
        let user = { (v: Vec3?) in v.map { r * $0 } }
        let l = user(joints.leftShoulder), rr = user(joints.rightShoulder)
        if let l, let rr, simd_length(SIMD2(l.x - rr.x, l.z - rr.z)) > 0.05 {
            let across = l - rr
            let degrees = atan2(-across.z, across.x) * radiansToDegrees
            turn.target = Quat(angle: max(-Self.maxTurn, min(Self.maxTurn, degrees)) * degreesToRadians, axis: Vec3(0, 1, 0))
            turn.seen = now
        }
        left.push(l, user(joints.leftElbow), user(joints.leftWrist), now: now)
        right.push(rr, user(joints.rightElbow), user(joints.rightWrist), now: now)
    }

    /// The pose to send with the frame at `now`.
    public mutating func pose(at now: TimeInterval) -> UpperBody {
        let dt = max(0, min(0.1, now - (last ?? now)))
        last = now
        turn.follow(rest: .identity, now: now, dt: dt)
        return UpperBody(
            torsoTurn: Euler(turn.value).yaw,
            left: left.follow(turn: turn.value, now: now, dt: dt),
            right: right.follow(turn: turn.value, now: now, dt: dt))
    }

    /// The upper arm's rotation from the T-pose. The elbow is a hinge that bends toward the front
    /// (+z) in a T-pose, so where the forearm goes tells how the upper arm is twisted.
    static func upperArm(side: Double, along: Vec3, bend forearm: Vec3?) -> Quat {
        // Without a bend the twist can't be seen: turn the arm there the shortest way.
        let untwisted = simd_quaternion(Vec3(side, 0, 0), along).act(Vec3(0, 0, 1))
        var front = untwisted
        if let forearm {
            let sideways = forearm - along * simd_dot(forearm, along)
            let bend = simd_length(sideways)
            // Fades in, because a nearly straight arm gives a random direction.
            let t = max(0, min(1, (bend - 0.15) / 0.25))
            let weight = t * t * (3 - 2 * t)
            if weight > 0 {
                let mixed = sideways / bend * weight + untwisted * (1 - weight)
                if simd_length(mixed) > 1e-3 { front = simd_normalize(mixed) }
            }
        }
        let x = along * side
        return Quat(Mat3(x, simd_cross(front, x), front)).normalized
    }
}
