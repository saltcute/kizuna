import Foundation
import simd

/// How this user sits and leans, measured during the position calibration if the shoulders are in view.
/// The hips are nearly always behind the desk; how far the shoulders go while leaning tells where the
/// body bends.
public struct BodyCalibration: Equatable, Sendable, Codable {
    /// Head minus chest while sitting normally, user frame, metres.
    public var gap: Vec3
    /// How far the chest goes when the head goes 1, leaning. Nil if the lean didn't look like one.
    public var shoulderShare: Double?
    /// What the detector calls the torso's turn while facing the monitor, degrees.
    public var torsoTurn: Double

    public init(gap: Vec3, shoulderShare: Double?, torsoTurn: Double) {
        self.gap = gap
        self.shoulderShare = shoulderShare
        self.torsoTurn = torsoTurn
    }
}

/// Collects what the body does during the position calibration's rest and lean.
struct BodyCalibrator: Sendable {
    private struct Sample { var at: TimeInterval, head: Vec3, chest: Vec3, across: Vec3? }
    private struct Mean { var head: Vec3, chest: Vec3, across: Vec3? }
    private var recent: [Sample] = []
    private var rest: Mean?
    private var lean: Mean?

    /// All in the phone frame. `across`: from the right to the left shoulder.
    mutating func push(head: Vec3, chest: Vec3, across: Vec3?, at now: TimeInterval) {
        recent.append(Sample(at: now, head: head, chest: chest, across: across))
        recent.removeAll { $0.at < now - 1 }
    }

    /// The head calibration captured a point just now.
    mutating func captured(_ step: HeadCalibrator.Step, at now: TimeInterval) {
        // The head was still for this long.
        let still = recent.filter { $0.at > now - 0.5 }
        var mean: Mean?
        if !still.isEmpty {
            let n = Double(still.count), across = still.compactMap(\.across)
            mean = Mean(
                head: still.reduce(.zero) { $0 + $1.head } / n, chest: still.reduce(.zero) { $0 + $1.chest } / n,
                across: across.isEmpty ? nil : across.reduce(.zero, +) / Double(across.count))
        }
        if step == .rest { rest = mean }
        if step == .lean { lean = mean }
    }

    /// - Parameter r: phone frame → user frame.
    func result(r: Mat3) -> BodyCalibration? {
        guard let rest else { return nil }
        var share: Double?
        if let lean {
            let level = Vec3(1, 0, 1)
            let head = r * (lean.head - rest.head) * level, chest = r * (lean.chest - rest.chest) * level
            let s = simd_dot(chest, head) / max(1e-9, simd_length_squared(head))
            // Rolled forward, or only stretched the neck.
            if s > 0.4 && s < 0.85 { share = s }
        }
        let across = rest.across.map { r * $0 }
        let turn = across.map { atan2(-$0.z, $0.x) * radiansToDegrees } ?? 0
        return BodyCalibration(gap: r * (rest.head - rest.chest), shoulderShare: share, torsoTurn: abs(turn) < 40 ? turn : 0)
    }
}
