import Foundation
import simd
import Testing

@testable import KizunaCore

func expectClose(
    _ a: Double, _ b: Double, _ tolerance: Double = 1e-6, sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(abs(a - b) < tolerance, "\(a) vs \(b)", sourceLocation: sourceLocation)
}

func expectClose(
    _ a: Vec3, _ b: Vec3, _ tolerance: Double = 1e-6, sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(simd_length(a - b) < tolerance, "\(a) vs \(b)", sourceLocation: sourceLocation)
}

func expectClose(
    _ a: Quat, _ b: Quat, _ tolerance: Double = 1e-6, sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(a.angle(to: b) < tolerance, "\(a) vs \(b)", sourceLocation: sourceLocation)
}

/// A phone placed off to one side: turns user-frame motion into what that phone sees.
struct Rig {
    let r: Mat3
    let rest = Vec3(0.05, 0.12, 0.55)
    /// At rest the user faces the monitor, so the neutral head's axes are the user frame.
    var h0: Quat { Quat(r).conjugate * HeadFrame.straightOnQ }
    /// Gravity's opposite as the phone sees it.
    var up: Vec3 { r.transpose * Vec3(0, 1, 0) }

    init(yaw: Double = 0, pitch: Double = 0, roll: Double = 0) {
        r = Mat3(Euler(yaw: yaw, pitch: pitch, roll: roll).quaternion) * HeadFrame.straightOn
    }

    func position(_ user: Vec3) -> Vec3 { r.transpose * user + rest }
    func rotation(_ user: Quat) -> Quat { Quat(r).conjugate * user * Quat(r) * h0 }
}

let tiltedAxis = simd_normalize(Vec3(0.16, 0.961, -0.226))

/// Head changes for a slow sweep about `axis`: 0 → +max → −max → 0.
func sweep(_ axis: Vec3, _ maxDegrees: Double, steps: Int = 120) -> [Quat] {
    (0...steps).map { i in
        Quat(angle: maxDegrees * degreesToRadians * sin(2 * .pi * Double(i) / Double(steps)), axis: axis)
    }
}
