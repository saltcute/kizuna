import Foundation
import simd

/// The One Euro filter (Casiez, Roussel and Vogel, 2012) for the head and the gaze: strong while still,
/// where noise shows, and light while moving, where lag does. ARKit's pose is noisy, the more so the
/// farther away the user sits (measured in docs/protocols.md).
///
/// Works on corrected poses, so calibration sees the raw data.
struct HeadSmoother: Sendable {
    /// After the face was lost, take this long to follow it fully again, or the head would snap.
    static let easing: TimeInterval = 0.3
    /// After a gap this long the old pose means nothing.
    private static let maxGap: TimeInterval = 0.5
    /// Hz, for the speed that the smoothing depends on.
    private static let speedCutoff = 1.0

    private struct Tuning {
        /// Hz while still.
        var cutoff: Double
        /// Hz more for every degree or centimetre per second.
        var perSpeed: Double

        /// Each step of the strength changes both by the same factor.
        init(strength: Double) {
            let k = pow(1.0 / 16, min(1, strength))
            (cutoff, perSpeed) = (6 * k, 1.2 * k)
        }
    }

    /// How far to go toward a new value in `dt`, for a low-pass filter.
    private static func share(_ cutoff: Double, _ dt: Double) -> Double { 1 / (1 + 1 / (2 * .pi * cutoff * dt)) }

    private struct Track {
        /// Per second, with its direction: noise cancels out in it, but wouldn't in a mere speed.
        private var velocity = Vec3.zero

        /// - Parameter step: how far the input went since the last frame, degrees or centimetres.
        mutating func share(_ step: Vec3, dt: Double, _ tuning: Tuning) -> Double {
            velocity += (step / dt - velocity) * HeadSmoother.share(HeadSmoother.speedCutoff, dt)
            return HeadSmoother.share(tuning.cutoff + tuning.perSpeed * simd_length(velocity), dt)
        }
    }

    private struct Turn {
        private var track = Track()
        private var raw: Quat
        private(set) var value: Quat

        init(_ q: Quat) { (raw, value) = (q, q) }

        mutating func push(_ q: Quat, dt: Double, _ tuning: Tuning, limit: Double) {
            let d = raw.conjugate * q
            // The rotation vector, exact enough for the small step between two frames.
            let step = d.imag * (d.real < 0 ? -2 : 2) * radiansToDegrees
            raw = q
            value = simd_slerp(value, q, min(limit, track.share(step, dt: dt, tuning))).normalized
        }

        /// Continue from the same value, without taking the jump to `q` for speed.
        mutating func resume(at q: Quat) { (raw, track) = (q, Track()) }
    }

    private struct State {
        var time: TimeInterval
        /// When the face came back.
        var foundAt: TimeInterval = -.infinity
        var wasFound = true
        var head, leftEye, rightEye: Turn
        var position = Track()
        var rawPosition: Vec3
        var pose: CorrectedPose
    }
    private var state: State?

    /// Start over from the next frame, when the poses change their meaning.
    mutating func reset() { state = nil }

    /// - Parameter strength: 0 (exact passthrough) to 1.
    mutating func apply(to frame: inout OutputFrame, strength: Double) {
        guard strength > 0 else {
            state = nil
            return
        }
        guard var s = state else {
            if frame.faceFound { state = Self.start(frame) }
            return
        }
        let dt = frame.time - s.time
        guard dt > 0, dt < Self.maxGap else {
            state = frame.faceFound ? Self.start(frame) : nil
            return
        }
        s.time = frame.time
        if frame.faceFound {
            let pose = frame.pose
            if !s.wasFound {
                s.foundAt = frame.time - dt
                s.head.resume(at: pose.rotation)
                s.leftEye.resume(at: frame.leftEye)
                s.rightEye.resume(at: frame.rightEye)
                s.position = Track()
                s.rawPosition = pose.userPosition
            }
            let tuning = Tuning(strength: strength), limit = min(1, (frame.time - s.foundAt) / Self.easing)
            s.head.push(pose.rotation, dt: dt, tuning, limit: limit)
            s.leftEye.push(frame.leftEye, dt: dt, tuning, limit: limit)
            s.rightEye.push(frame.rightEye, dt: dt, tuning, limit: limit)
            let share = min(limit, s.position.share((pose.userPosition - s.rawPosition) * 100, dt: dt, tuning))
            s.rawPosition = pose.userPosition
            // Both are the same point in different axes, so one share keeps them together.
            s.pose.userPosition += (pose.userPosition - s.pose.userPosition) * share
            s.pose.position += (pose.position - s.pose.position) * share
            s.pose.rotation = s.head.value
        }
        s.wasFound = frame.faceFound
        state = s
        frame.pose = s.pose
        frame.leftEye = s.leftEye.value
        frame.rightEye = s.rightEye.value
    }

    private static func start(_ frame: OutputFrame) -> State {
        State(
            time: frame.time, head: Turn(frame.pose.rotation), leftEye: Turn(frame.leftEye),
            rightEye: Turn(frame.rightEye), rawPosition: frame.pose.userPosition, pose: frame.pose)
    }
}
