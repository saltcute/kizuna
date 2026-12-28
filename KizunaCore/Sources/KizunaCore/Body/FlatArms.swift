import Foundation
import simd

/// Guesses the arms' depth from a flat picture, for phones on which Vision's 3D request finds nobody
/// (seen on an iPhone XR). An arm that looks shorter than it is points toward the camera or away from
/// it; hands are nearly always in front of the body, so toward is assumed.
struct FlatArms: Sendable {
    /// One person's joints: x = right in the picture, y = up, square units. Nil = not seen.
    struct Points: Sendable {
        var leftShoulder, leftElbow, leftWrist, rightShoulder, rightElbow, rightWrist: SIMD2<Double>?
    }

    /// Metres between the joints of an average adult. Only their proportions matter.
    private static let shoulders = 0.36, upperArm = 0.28, forearm = 0.25

    /// Picture units per metre.
    private var scale = 0.0

    /// Joints in the picture's axes, z = toward the camera.
    mutating func joints(_ p: Points) -> BodyJoints {
        // Nothing looks longer than it is, so the longest-looking part tells the size. Remembered for a
        // while, or an arm would seem to stretch whenever everything points at the camera.
        func size(_ a: SIMD2<Double>?, _ b: SIMD2<Double>?, _ length: Double) -> Double {
            guard let a, let b else { return 0 }
            return simd_length(a - b) / length
        }
        scale = max(
            scale * 0.99, size(p.leftShoulder, p.rightShoulder, Self.shoulders),
            size(p.leftShoulder, p.leftElbow, Self.upperArm), size(p.rightShoulder, p.rightElbow, Self.upperArm),
            size(p.leftElbow, p.leftWrist, Self.forearm), size(p.rightElbow, p.rightWrist, Self.forearm))
        guard scale > 1e-6 else { return BodyJoints() }

        func next(_ from: Vec3?, _ to: SIMD2<Double>?, _ length: Double) -> Vec3? {
            guard let from, let to else { return nil }
            let flat = to / scale - SIMD2(from.x, from.y)
            // A little less than the length: near it, the depth would jump with every bit of noise.
            let missing = max(0, pow(length * 0.93, 2) - simd_length_squared(flat))
            return Vec3(from.x + flat.x, from.y + flat.y, from.z + sqrt(missing))
        }
        func start(_ shoulder: SIMD2<Double>?) -> Vec3? { shoulder.map { Vec3($0.x / scale, $0.y / scale, 0) } }
        var out = BodyJoints(leftShoulder: start(p.leftShoulder), rightShoulder: start(p.rightShoulder))
        out.leftElbow = next(out.leftShoulder, p.leftElbow, Self.upperArm)
        out.leftWrist = next(out.leftElbow, p.leftWrist, Self.forearm)
        out.rightElbow = next(out.rightShoulder, p.rightElbow, Self.upperArm)
        out.rightWrist = next(out.rightElbow, p.rightWrist, Self.forearm)
        out.torsoTurnIsKnown = false
        return out
    }
}
