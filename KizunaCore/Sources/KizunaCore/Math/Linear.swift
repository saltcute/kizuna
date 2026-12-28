import Foundation
import simd

/// Positions are metres.
public typealias Vec3 = SIMD3<Double>
/// Unit quaternion.
public typealias Quat = simd_quatd
public typealias Mat3 = simd_double3x3

let degreesToRadians = Double.pi / 180
let radiansToDegrees = 180 / Double.pi

extension Quat {
    public static let identity = Quat(ix: 0, iy: 0, iz: 0, r: 1)

    /// Angle in radians between two orientations (0 when equal, blind to the sign of `q`).
    public func angle(to other: Quat) -> Double {
        2 * acos(min(1, abs(simd_dot(vector, other.vector))))
    }
}

extension Mat3 {
    public static let identity = Mat3(diagonal: Vec3(1, 1, 1))

    /// True for a proper rotation: orthonormal with determinant +1.
    public func isRotation(tolerance: Double = 1e-6) -> Bool {
        let p = self * transpose
        let close = (0..<3).allSatisfy { simd_reduce_max(simd_abs(p[$0] - Mat3.identity[$0])) < tolerance }
        return close && abs(determinant - 1) < tolerance
    }
}

/// Unsigned angle between two directions, degrees.
func degreesBetween(_ a: Vec3, _ b: Vec3) -> Double {
    atan2(simd_length(simd_cross(a, b)), simd_dot(a, b)) * radiansToDegrees
}
