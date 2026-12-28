import Foundation
import simd

/// Notices when the phone probably isn't where it was calibrated.
struct PhoneMovedDetector: Sendable {
    /// Gravity seen from the phone may differ this much from the calibration, for this long. A tap
    /// on the screen rocks the stand for a moment, which doesn't count.
    static let tiltDegrees = 4.0
    static let tiltSeconds: TimeInterval = 1
    /// After the face has been lost this long, a jump this big means the phone was picked up.
    static let lostSeconds: TimeInterval = 2
    static let jumpMetres = 0.08
    static let jumpDegrees = 25.0

    private var tiltedSince: TimeInterval?
    private var lostSince: TimeInterval?
    private var lastGood: (position: Vec3, rotation: Quat)?
    private var isTilted = false
    private var hasJumped = false
    private var isDismissed = false

    var mayHaveMoved: Bool { (isTilted || hasJumped) && !isDismissed }

    /// Hide the warning until its cause clears.
    mutating func dismiss() {
        hasJumped = false
        isDismissed = isTilted
    }

    mutating func push(_ f: TrackingFrame, calibration: PhoneCalibration) {
        if let up = calibration.up, degreesBetween(up, f.up) > Self.tiltDegrees {
            let since = tiltedSince ?? f.time
            tiltedSince = since
            if f.time - since >= Self.tiltSeconds { isTilted = true }
        } else {
            tiltedSince = nil
            isTilted = false
            isDismissed = false
        }

        guard f.faceFound else {
            lostSince = lostSince ?? f.time
            return
        }
        if calibration.isCalibrated, let lostSince, let lastGood, f.time - lostSince >= Self.lostSeconds {
            hasJumped = simd_length(f.position - lastGood.position) > Self.jumpMetres
                || f.rotation.angle(to: lastGood.rotation) * radiansToDegrees > Self.jumpDegrees
        }
        lostSince = nil
        lastGood = (f.position, f.rotation)
    }
}

/// Both eyes held closed for a while. Fires once, then again only after the eyes have opened.
struct EyesClosedGesture: Sendable {
    static let threshold = 0.8
    static let hold: TimeInterval = 2

    private var closedSince: TimeInterval?
    private var hasFired = false

    mutating func push(_ f: TrackingFrame) -> Bool {
        guard f.faceFound, f.blendShapes[.eyeBlinkLeft] > Self.threshold,
            f.blendShapes[.eyeBlinkRight] > Self.threshold
        else {
            closedSince = nil
            hasFired = false
            return false
        }
        let since = closedSince ?? f.time
        closedSince = since
        guard !hasFired, f.time - since >= Self.hold else { return false }
        hasFired = true
        return true
    }
}
