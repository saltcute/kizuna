import Foundation
import simd

/// Places elbows and wrists with the depth camera. Vision's 3D joints are right in the picture, but
/// their distance is a guess, and was up to 45° off the depth camera's.
/// One for each arm.
struct DepthArms {
    /// Metres, an average adult's to begin with. Learned, since people differ by a quarter.
    private(set) var upperArm = 0.3
    private(set) var forearm = 0.23

    /// Follows the median, so that wrong readings hardly matter.
    private static func learn(_ length: inout Double, _ sight: Sight, from p: Vec3, average: Double) {
        guard let d = sight.distance else { return }
        let l = simd_length(sight.point(d) - p)
        guard l > 0.6 * average && l < 1.3 * average else { return }
        length = min(max(length + (l > length ? 0.0003 : -0.0003), 0.75 * average), 1.15 * average)
    }

    /// Where a joint is seen, and the distance measured there. x = right, y = up from the picture's
    /// middle, for a distance of 1.
    struct Sight {
        var ray: SIMD2<Double>
        var distance: Double?

        /// Picture axes, z = toward the camera.
        func point(_ distance: Double) -> Vec3 { Vec3(ray.x, ray.y, -1) * distance }
    }

    /// The last bone, which tells more than Vision about a joint that is covered for a moment.
    private struct Last {
        var bone: Vec3
        var at: TimeInterval
        /// When its end was last really measured.
        var seenAt: TimeInterval
    }
    private var lastUpper: Last?
    private var lastFore: Last?

    /// The bones shoulder → elbow and elbow → wrist, or nil where they can't be told.
    /// - Parameter guess: the same bones according to Vision.
    mutating func bones(
        _ shoulder: Sight?, _ elbow: Sight?, _ wrist: Sight?, guess: (upper: Vec3?, fore: Vec3?), at now: TimeInterval
    ) -> (upper: Vec3?, fore: Vec3?) {
        guard let shoulder, let d = shoulder.distance, let elbow else { return (nil, nil) }
        let s = shoulder.point(d), e = Self.joint(from: s, elbow, length: upperArm, guess.upper, &lastUpper, at: now)
        let w = wrist.map { Self.joint(from: e, $0, length: forearm, guess.fore, &lastFore, at: now) }
        Self.learn(&upperArm, elbow, from: s, average: 0.3)
        if let wrist { Self.learn(&forearm, wrist, from: e, average: 0.23) }
        return (e - s, w.map { $0 - e })
    }

    private static func joint(
        from p: Vec3, _ sight: Sight, length: Double, _ vision: Vec3?, _ last: inout Last?, at now: TimeInterval
    ) -> Vec3 {
        // Without a real measurement for a second, start over rather than hold on to a mistake.
        let recent = last.flatMap { now - $0.seenAt < 1 ? $0 : nil }
        if let d = sight.distance {
            let seen = sight.point(d), l = simd_length(seen - p)
            // A hand in front of the elbow can be just as far from the shoulder, but gets there in no time.
            let jumped = recent.map {
                degrees(seen - p, $0.bone) > min(60, max(25, 600 * (now - $0.at)))
            } ?? false
            if l > 0.7 * length && l < 1.2 * length && !jumped {
                last = Last(bone: seen - p, at: now, seenAt: now)
                return seen
            }
        }
        let found = onSight(from: p, sight, length: length, recent?.bone ?? vision)
        last = recent.map { Last(bone: found - p, at: now, seenAt: $0.seenAt) }
        return found
    }

    private static func degrees(_ a: Vec3, _ b: Vec3) -> Double {
        atan2(simd_length(simd_cross(a, b)), simd_dot(a, b)) * radiansToDegrees
    }

    private static func onSight(from p: Vec3, _ sight: Sight, length: Double, _ guess: Vec3?) -> Vec3 {
        // Something is in front of it, or the hand was too fast. It must lie on its line of sight, a
        // bone's length away: that leaves two places.
        let q = sight.point(1), a = simd_length_squared(q), b = simd_dot(q, p)
        let inside = b * b - a * (simd_length_squared(p) - length * length)
        guard inside > 0 else { return q * (b / a) }
        let near = q * ((b - sqrt(inside)) / a), far = q * ((b + sqrt(inside)) / a)
        guard let guess else { return near }
        return simd_dot(near - p, guess) >= simd_dot(far - p, guess) ? near : far
    }
}
