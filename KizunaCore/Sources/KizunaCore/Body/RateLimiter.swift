import Foundation

/// Picks which camera frames to use for a lower rate. Keeps to the rate on average, since the frames
/// rarely fall exactly on its beat.
public struct RateLimiter: Sendable {
    private var next: TimeInterval = -.infinity

    public init() {}

    /// Whether to use the frame at `now`.
    public mutating func take(_ now: TimeInterval, perSecond rate: Double) -> Bool {
        // Frames arrive a little early or late.
        guard now >= next - 0.004 else { return false }
        // After falling behind, go on from here instead of catching up.
        next = max(next + 1 / rate, now)
        return true
    }
}
