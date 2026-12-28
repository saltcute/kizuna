import Foundation
import simd

/// Splits the head's offset into leaning and moving. Someone who moves takes the shoulders along just
/// as far; someone who leans turns about the hips, so the shoulders go only part of the way.
struct LeanEstimator: Sendable {
    /// How far the shoulders go when the head goes 1, leaning: their heights above the hips.
    static let shoulderShare = 0.65
    private let share: Double
    /// Seconds in which the neutral gap adapts.
    private let patience: Double
    /// Go on with the last measurement this long.
    private static let hold: TimeInterval = 1

    /// Head minus shoulders while sitting at the neutral position, user frame.
    private var neutral: Vec3?
    private var neutralAt: TimeInterval = 0
    private var measured: (lean: Vec3, at: TimeInterval)?
    private var value: Vec3?
    private var last: TimeInterval = 0

    init(_ body: BodyCalibration? = nil) {
        share = body?.shoulderShare ?? Self.shoulderShare
        neutral = body.map { $0.gap * Vec3(1, 0, 1) }
        patience = body == nil ? 3 : 30
    }

    /// - Parameters:
    ///   - head: offset from neutral, user frame, when the picture was taken.
    ///   - shoulders: the point between them, relative to the same origin as `head`.
    mutating func push(head: Vec3, shoulders: Vec3, at now: TimeInterval) {
        let gap = (head - shoulders) * Vec3(1, 0, 1)
        // Also learned on the way: it drifts with the posture.
        if simd_length(head * Vec3(1, 0, 1)) < 0.04 {
            let dt = max(0, min(0.2, now - neutralAt))
            neutral = neutral.map { $0 + (gap - $0) * (1 - exp(-dt / patience)) } ?? gap
            neutralAt = now
        }
        guard let neutral else { return }
        let lean = (gap - neutral) / (1 - share)
        // More than anyone leans: a hand in front of the chest, say.
        guard simd_length(lean) < 0.6 else { return }
        measured = (lean, now)
    }

    /// The part of `head` that is leaning.
    /// - Parameter share: what to assume without a measurement.
    mutating func lean(_ head: Vec3, share: Double, at now: TimeInterval) -> Vec3 {
        var goal = head * share
        if let measured, now - measured.at < Self.hold {
            // No further than the head went, and not the other way: that would be noise.
            for i in [0, 2] {
                goal[i] = head[i] >= 0 ? min(max(measured.lean[i], 0), head[i]) : max(min(measured.lean[i], 0), head[i])
            }
        }
        goal.y = 0
        let dt = max(0, min(0.1, now - last))
        last = now
        value = value.map { $0 + (goal - $0) * (1 - exp(-dt / 0.15)) } ?? goal
        return value!
    }
}
