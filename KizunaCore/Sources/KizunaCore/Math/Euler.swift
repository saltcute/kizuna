import Foundation
import simd

/// Euler angles in degrees, in the canonical phone frame
/// (x = right as the user sees the screen, y = up, z = out of the screen toward the user):
///
///     H = Ry(yaw) · Rx(pitch) · Rz(roll)        (right-handed rotations)
///
/// For a head facing the phone (nose along −z):
/// +yaw turns the face toward the user's left, +pitch tilts the face up,
/// +roll tilts the top of the head toward the user's left.
public struct Euler: Equatable, Sendable, Codable {
    public var yaw: Double
    public var pitch: Double
    public var roll: Double

    public init(yaw: Double = 0, pitch: Double = 0, roll: Double = 0) {
        self.yaw = yaw
        self.pitch = pitch
        self.roll = roll
    }

    public init(_ q: Quat) {
        // M = Ry·Rx·Rz ⇒ m12 = −sin(pitch), m02 = cos(p)sin(yaw), m22 = cos(p)cos(yaw),
        // m10 = cos(p)sin(roll), m11 = cos(p)cos(roll). simd is column-major: m[c][r].
        let m = Mat3(q)
        let sinPitch = max(-1, min(1, -m[2][1]))
        pitch = asin(sinPitch) * radiansToDegrees
        if abs(sinPitch) < 0.999999 {
            yaw = atan2(m[2][0], m[2][2]) * radiansToDegrees
            roll = atan2(m[0][1], m[1][1]) * radiansToDegrees
        } else {
            // Gimbal lock: fold everything into yaw.
            yaw = atan2(-m[0][2], m[0][0]) * radiansToDegrees
            roll = 0
        }
    }

    public var quaternion: Quat {
        Quat(angle: yaw * degreesToRadians, axis: Vec3(0, 1, 0))
            * Quat(angle: pitch * degreesToRadians, axis: Vec3(1, 0, 0))
            * Quat(angle: roll * degreesToRadians, axis: Vec3(0, 0, 1))
    }
}
