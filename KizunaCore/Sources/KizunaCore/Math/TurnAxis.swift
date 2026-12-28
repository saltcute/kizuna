import Foundation
import simd

/// Estimates the axis the head actually turns about while the user looks left and right, in the
/// neutral head's axes.
///
/// The neck does not turn about the face's up axis as the tracker sees it: the reference repo
/// measured a 16° tilt live, and every head turn leaked into pitch. The estimate is the
/// angle-weighted mean of each sample's rotation axis.
public struct TurnAxis: Sendable {
    public struct Measurement: Equatable, Sendable {
        public var axis: Vec3
        public var tiltDegrees: Double
    }

    /// Samples closer to rest than this say little about the axis and are mostly tracker noise.
    private static let minSampleDegrees = 8.0
    private static let up = Vec3(0, 1, 0)

    private let minTurn: Double
    private let maxTilt: Double
    private var sum = Vec3.zero
    private var last = 0.0
    /// Furthest turn so far each way, degrees.
    public private(set) var left = 0.0
    public private(set) var right = 0.0

    public init(minTurnDegrees: Double, maxTiltDegrees: Double = 35) {
        minTurn = minTurnDegrees
        maxTilt = maxTiltDegrees
    }

    /// `delta` is H0⁻¹·H.
    public mutating func push(_ delta: Quat) {
        var (axis, degrees) = Self.axisAngle(delta)
        // Align with the estimate so far rather than with up: a nod's axis is horizontal, and only
        // this way do its two directions get opposite signs (and the step ends in a clear failure).
        if simd_dot(axis, simd_length(sum) > 0 ? sum : Self.up) < 0 {
            axis = -axis
            degrees = -degrees
        }
        last = degrees
        left = max(left, degrees)
        right = max(right, -degrees)
        if abs(degrees) >= Self.minSampleDegrees { sum += axis * abs(degrees) }
    }

    /// Turned far enough both ways and back near the middle.
    public var isDone: Bool {
        left >= minTurn && right >= minTurn && abs(last) < Self.minSampleDegrees
    }

    public func result() -> Result<Measurement, FrameBuildError> {
        guard simd_length(sum) > 0 else { return .failure(.init(reason: "No head turn seen.")) }
        let axis = simd_normalize(sum)
        let tilt = degreesBetween(axis, Self.up)
        guard tilt <= maxTilt else {
            return .failure(.init(
                reason: "The head turn was tilted \(Int(tilt.rounded()))° from upright, more like a nod. "
                    + "Turn left and right with your chin level."))
        }
        return .success(.init(axis: axis, tiltDegrees: tilt))
    }

    /// Axis and signed angle of a head change, with the axis in the upper hemisphere so a left and a
    /// right turn share one axis and differ in sign (> 0 = left).
    static func axisAngle(_ q: Quat) -> (axis: Vec3, degrees: Double) {
        let s = simd_length(q.imag)
        guard s > 1e-9 else { return (up, 0) }
        var axis = q.imag / s
        var degrees = 2 * atan2(s, q.real) * radiansToDegrees
        if degrees > 180 { degrees -= 360 }
        if axis.y < 0 {
            axis = -axis
            degrees = -degrees
        }
        return (axis, degrees)
    }

    /// The shortest rotation taking the head's up axis onto `axis`.
    static func alignUp(to axis: Vec3) -> Quat {
        let v = simd_cross(up, simd_normalize(axis))
        let s = simd_length(v)
        guard s > 1e-12 else { return .identity }
        return Quat(angle: atan2(s, simd_dot(up, simd_normalize(axis))), axis: v / s)
    }
}
