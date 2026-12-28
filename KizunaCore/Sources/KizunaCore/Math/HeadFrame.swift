import Foundation
import simd

// Frames
// - Phone frame (canonical): x = right as the user sees the screen, y = up the screen,
//   z = out of the screen toward the user.
// - User frame: x = the user's left, y = up, z = forward (toward the monitor). Right-handed.
//
// R maps phone-frame vectors into the user frame; its rows are the user's left, up and forward
// axes expressed in phone coordinates.

public enum HeadFrame {
    /// R for a phone directly in front of the user, facing them: a 180° turn about y.
    public static let straightOn = Mat3(diagonal: Vec3(-1, 1, -1))
    static let straightOnQ = Quat(angle: .pi, axis: Vec3(0, 1, 0))

    /// How the phone is turned relative to a straight-on phone, degrees, in the user frame: yaw
    /// about up (> 0 = counter-clockwise from above), pitch about the user's left axis (> 0 =
    /// camera tilted upward, typical for a phone below the face), roll about forward.
    public static func phoneOffset(_ r: Mat3) -> Euler {
        Euler(Quat(r * straightOn.transpose))
    }
}

/// How the phone sits relative to the user, measured by calibration.
public struct PhoneCalibration: Equatable, Sendable {
    /// Rotation phone frame → user frame (rows: left, up, forward).
    public var r: Mat3
    /// Neutral head position (phone frame).
    public var p0: Vec3
    /// Neutral head orientation (phone frame).
    public var h0: Quat
    /// Axis the head turns about when looking left or right, in the neutral head's axes.
    public var turnAxis: Vec3?
    /// Which way was up (against gravity, phone frame) during the calibration. A different value
    /// later means the phone was tilted since.
    public var up: Vec3?
    /// Nil if the shoulders weren't measured.
    public var body: BodyCalibration?

    public init(r: Mat3, p0: Vec3, h0: Quat, turnAxis: Vec3? = nil, up: Vec3? = nil, body: BodyCalibration? = nil) {
        self.body = body
        self.r = r
        self.p0 = p0
        self.h0 = h0
        self.turnAxis = turnAxis
        self.up = up
    }

    /// Exact passthrough: what the phone reports is what is sent.
    public static let identity = PhoneCalibration(r: HeadFrame.straightOn, p0: .zero, h0: .identity)

    /// An uncalibrated placement has no rest point.
    public var isCalibrated: Bool { simd_length(p0) > 0 }

    /// The same calibration after the phone was turned in its place, so that `edge` is where the top
    /// was. For a real calibration only nearly right, because the camera isn't in the middle of the
    /// phone; without one, it keeps the passthrough upright in landscape.
    public func turned(_ edge: ScreenEdge) -> PhoneCalibration {
        guard edge != .top else { return self }
        let t = edge.upright.transpose
        return PhoneCalibration(
            r: r * t.transpose, p0: t * p0, h0: (Quat(t) * h0).normalized, turnAxis: turnAxis, up: up.map { t * $0 },
            body: body)
    }

    /// Where the phone stands as the user sees it, degrees: to their left (negative = right) and
    /// above their head (negative = below).
    public var phoneDirection: (left: Double, above: Double) {
        let toPhone = simd_normalize(-p0)
        let user = r * toPhone
        let level = up.map { simd_dot(toPhone, simd_normalize($0)) } ?? user.y
        return (atan2(user.x, user.z) * radiansToDegrees, asin(max(-1, min(1, level))) * radiansToDegrees)
    }
}

public struct FrameBuildError: Error, Equatable, Sendable {
    public var reason: String
}

extension HeadFrame {
    /// Build R from the rest point, the forward-lean point and the up direction (phone frame).
    ///
    /// The lean gives the user's forward axis and gravity gives which way is level, so
    /// left = up × forward. The reference repo had no gravity and had to assume that the phone's
    /// horizontal edge is level, or ask for a second lean to the left.
    public static func build(
        rest p0: Vec3, lean p1: Vec3, up: Vec3, minLean: Double, minPerpendicular: Double = 0.25
    ) -> Result<Mat3, FrameBuildError> {
        let lean = p1 - p0
        let distance = simd_length(lean)
        guard distance >= minLean else {
            let cm = { (m: Double) in String(format: "%.1f", m * 100) }
            return .failure(.init(reason: "Lean too small (\(cm(distance)) cm, need \(cm(minLean)) cm)."))
        }
        let f = lean / distance
        // The phone has to face the user, so any lean toward the monitor brings the head closer to
        // it (−z) unless the phone is turned more than 90°. Moving away means the user leaned back,
        // or started the routine while leaning.
        guard f.z < 0 else {
            return .failure(.init(
                reason: "The lean moved away from the phone. Sit normally first, then lean toward the monitor."))
        }
        let left = simd_cross(simd_normalize(up), f)
        guard simd_length(left) >= minPerpendicular else {
            return .failure(.init(reason: "The lean went mostly up or down. Lean toward the monitor."))
        }
        let l = simd_normalize(left)
        return .success(Mat3(rows: [l, simd_cross(f, l), f]))
    }
}

/// One corrected head pose.
public struct CorrectedPose: Equatable, Sendable {
    /// Offset from neutral, user frame.
    public var userPosition: Vec3
    /// Position as a straight-on phone would report it (phone frame).
    public var position: Vec3
    /// Rotation as a straight-on phone would report it (phone frame).
    public var rotation: Quat
}

/// A calibration prepared for per-frame use.
///
/// The emitted pose is what a phone straight in front of the user, at the same distance as the real
/// one, would report. The identity calibration is an exact passthrough.
public struct Corrector: Sendable {
    public let calibration: PhoneCalibration
    /// Where the neutral head sits for the virtual straight-on phone.
    private let virtualRest: Vec3
    /// Takes the head's up axis onto the measured turn axis; identity when unmeasured.
    private let turn: Quat
    private let leanPitchPerMetre: Double

    /// `leanPitchPer10cm`: pitch the tracker adds per 10 cm of leaning toward the monitor, degrees.
    public init(_ calibration: PhoneCalibration, leanPitchPer10cm: Double = 0) {
        self.calibration = calibration
        virtualRest = Vec3(0, 0, simd_length(calibration.p0))
        // A hand-edited file could hold a zero vector; treat that as unmeasured.
        turn = calibration.turnAxis.flatMap { simd_length($0) > 0.5 ? TurnAxis.alignUp(to: $0) : nil } ?? .identity
        // Without a rest point "forward" is the absolute distance to the phone; removing pitch from
        // that would tilt the passthrough.
        leanPitchPerMetre = calibration.isCalibrated ? leanPitchPer10cm * 10 : 0
    }

    public func correct(position: Vec3, rotation: Quat) -> CorrectedPose {
        let user = calibration.r * (position - calibration.p0)
        // Δ = H0⁻¹·H is the head's change from neutral in the neutral head's own axes. The user
        // faces the monitor at rest, so those axes already are the user frame and R is not needed.
        // `turn` then makes the axis the head really turns about the up axis; without it a turn
        // about a tilted axis reads as yaw plus pitch.
        let delta = turn.conjugate * (calibration.h0.conjugate * rotation) * turn
        let unpitch = leanPitchPerMetre == 0
            ? Quat.identity
            : Quat(angle: -leanPitchPerMetre * user.z * degreesToRadians, axis: Vec3(1, 0, 0))
        return CorrectedPose(
            userPosition: user,
            position: HeadFrame.straightOn.transpose * user + virtualRest,
            rotation: unpitch * delta
        )
    }

    /// Phone position and camera direction in the user frame, relative to the neutral head.
    public var phoneInUserFrame: (position: Vec3, facing: Vec3) {
        (calibration.r * -calibration.p0, calibration.r * Vec3(0, 0, 1))
    }
}

// Stored in the reference repo's JSON shape: R row by row, quaternions as [x, y, z, w].
extension PhoneCalibration: Codable {
    enum CodingKeys: String, CodingKey { case r = "R", p0, h0, turnAxis, up, body }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let m = try c.decode([Double].self, forKey: .r)
        guard m.count == 9 else {
            throw DecodingError.dataCorruptedError(forKey: .r, in: c, debugDescription: "R needs 9 numbers")
        }
        r = Mat3(rows: [Vec3(m[0], m[1], m[2]), Vec3(m[3], m[4], m[5]), Vec3(m[6], m[7], m[8])])
        guard r.isRotation(tolerance: 1e-3) else {
            throw DecodingError.dataCorruptedError(forKey: .r, in: c, debugDescription: "R is not a rotation")
        }
        p0 = try c.decode(Vec3.self, forKey: .p0)
        h0 = Quat(vector: try c.decode(SIMD4<Double>.self, forKey: .h0)).normalized
        turnAxis = try c.decodeIfPresent(Vec3.self, forKey: .turnAxis)
        up = try c.decodeIfPresent(Vec3.self, forKey: .up)
        body = try c.decodeIfPresent(BodyCalibration.self, forKey: .body)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let t = r.transpose
        try c.encode((0..<3).flatMap { [t[$0].x, t[$0].y, t[$0].z] }, forKey: .r)
        try c.encode(p0, forKey: .p0)
        try c.encode(h0.vector, forKey: .h0)
        try c.encodeIfPresent(turnAxis, forKey: .turnAxis)
        try c.encodeIfPresent(up, forKey: .up)
        try c.encodeIfPresent(body, forKey: .body)
    }
}
