import Foundation
import simd

/// A made-up user in front of a phone that stands off to one side. It follows the calibration
/// prompts, so the whole app can be run without a TrueDepth camera. Like a real tracker, it reports
/// a resting face that isn't zero, eyes that never quite reach 1, and a tilted head-turn axis.
public struct SyntheticFace: Sendable {
    public enum Act: Sendable {
        /// Looks around, sways, blinks and talks.
        case idle
        case still, leanForward, turnHead, closeEyes, openWide
    }

    /// What to report as the camera's settings.
    public var light: CameraLight?

    private let r: Mat3
    private let rest: Vec3
    private let h0: Quat
    /// About 13° from upright.
    private let neck = simd_normalize(Vec3(0.12, 0.97, -0.19))
    private var act = Act.idle
    private var actStart: TimeInterval?
    private var lean = 0.0
    private var blink = 0.0
    private var wide = 0.0
    private var sway = 1.0
    private var lastTime: TimeInterval?

    /// Degrees from straight on, see `HeadFrame.phoneOffset`.
    public init(phone: Euler = Euler(yaw: 30, pitch: 12), distance: Double = 0.55) {
        r = Mat3(phone.quaternion) * HeadFrame.straightOn
        rest = Vec3(0, 0, distance)
        h0 = Quat(r).conjugate * HeadFrame.straightOnQ
    }

    public mutating func perform(_ act: Act) {
        self.act = act
        actStart = nil
    }

    public mutating func frame(at t: TimeInterval) -> TrackingFrame {
        let dt = min(0.1, t - (lastTime ?? t))
        lastTime = t
        let start = actStart ?? t
        actStart = start
        let elapsed = t - start

        // Ease toward what the act asks for, at about human speed.
        func ease(_ value: inout Double, to target: Double, over seconds: Double) {
            value += (target - value) * (1 - exp(-dt * 4 / seconds))
        }
        let isIdle = act == .idle
        ease(&lean, to: act == .leanForward ? 0.12 : isIdle ? 0.05 + 0.05 * sin(t * 0.9) : 0, over: 0.7)
        ease(&sway, to: isIdle ? 1 : 0, over: 0.7)
        let blinks = act != .closeEyes && act != .openWide && act != .still && t.truncatingRemainder(dividingBy: 3.7) < 0.15
        ease(&blink, to: act == .closeEyes || blinks ? 1 : 0, over: 0.15)
        ease(&wide, to: act == .openWide ? 1 : 0, over: 0.3)

        let user = Vec3(0.03 * sway * sin(t * 0.6), 0, lean)
        // One slow sweep left and right, then back to the middle.
        let sweep = act == .turnHead && elapsed > 1 && elapsed < 5 ? 32 * sin(2 * .pi * (elapsed - 1) / 4) : 0
        let turn = Quat(angle: (sweep + sway * 14 * sin(t * 0.7)) * degreesToRadians, axis: neck)
            * Euler(pitch: sway * 5 * sin(t * 1.1), roll: sway * 4 * sin(t * 0.5)).quaternion

        var shapes = BlendShapes()
        shapes[.eyeBlinkLeft] = 0.12 + 0.66 * blink - 0.12 * wide
        shapes[.eyeBlinkRight] = 0.15 + 0.6 * blink - 0.15 * wide
        shapes[.eyeWideLeft] = 0.04 + 0.45 * wide
        shapes[.eyeWideRight] = 0.03 + 0.42 * wide
        shapes[.mouthSmileLeft] = 0.18 + 0.4 * sway * max(0, sin(t * 0.4))
        shapes[.mouthSmileRight] = 0.14 + 0.4 * sway * max(0, sin(t * 0.4))
        shapes[.jawOpen] = 0.03 + 0.3 * sway * max(0, sin(t * 5) * sin(t * 0.8))
        shapes[.browInnerUp] = 0.08 + 0.3 * wide
        shapes[.eyeLookOutLeft] = 0.2

        return TrackingFrame(
            time: t, faceFound: true, position: r.transpose * user + rest, rotation: h0 * turn,
            up: r.transpose * Vec3(0, 1, 0), blendShapes: shapes, light: light)
    }
}

extension SyntheticFace {
    /// The left hand opens and closes, its palm toward the monitor.
    private func openAndClose(_ t: TimeInterval, along: Vec3) -> HandPose {
        let x = simd_normalize(along), up = simd_normalize(simd_cross(simd_cross(x, Vec3(0, 0, -1)), x))
        let close = 0.5 - 0.5 * cos(t * 2)
        let bend = HandBend(thumb: Vec3(0.4, 0.6, 0.2) * close, fingers: .init(repeating: Vec3(1.2, 1.5, 0) * close, count: 4))
        return HandPose(rotation: r.transpose * Mat3(x, up, simd_cross(x, up)), fingers: bend.leftFingers)
    }

    /// The left arm waves; the right hand comes and goes, as if it were under the desk half the time.
    func body(at t: TimeInterval) -> BodyJoints {
        let wave = act == .idle ? 1.0 : 0.0
        let phone = { (user: Vec3) in r.transpose * (user + Vec3(0, -0.25, lean)) + rest }
        let left = Vec3(0.17, 0, 0), leftElbow = left + Vec3(0.12, -0.24 + 0.1 * wave, 0.08)
        let right = Vec3(-0.17, 0, 0), rightElbow = right + Vec3(-0.08, -0.26, 0.06)
        let hand = simd_normalize(Vec3(0.5 * sin(t * 3), 1, 0.3)) * 0.25 * wave + Vec3(0.02, -0.2, 0.14) * (1 - wave)
        var out = BodyJoints(
            leftShoulder: phone(left), leftElbow: phone(leftElbow), leftWrist: phone(leftElbow + hand),
            rightShoulder: phone(right), rightElbow: phone(rightElbow),
            rightWrist: t.truncatingRemainder(dividingBy: 8) < 4 ? phone(rightElbow + Vec3(0.05, 0.02, 0.24)) : nil,
            leftHand: openAndClose(t, along: hand))
        // It leans, so the shoulders go less far than the head.
        out.chest = r.transpose * Vec3(0, -0.25, lean * LeanEstimator.shoulderShare) + rest
        return out
    }
}

extension HeadCalibrator.Step {
    var act: SyntheticFace.Act {
        switch self {
        case .getReady, .rest: .still
        case .lean: .leanForward
        case .turn: .turnHead
        }
    }
}

extension FaceCalibrator.Step {
    var act: SyntheticFace.Act {
        switch self {
        case .getReady, .neutral: .still
        case .eyesClosed: .closeEyes
        case .eyesWide: .openWide
        }
    }
}
