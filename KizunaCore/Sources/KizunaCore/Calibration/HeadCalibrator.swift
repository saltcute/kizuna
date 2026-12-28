import Foundation
import simd

/// Guided capture of where the user is relative to the phone: rest → lean forward → head turn.
/// Each point is captured by itself once the head holds still; the turn ends once the head has
/// turned far enough both ways and come back.
public struct HeadCalibrator: Sendable {
    public enum Step: Int, CaseIterable, Sendable {
        case getReady, rest, lean, turn

        /// Also spoken, because the user is looking at the monitor and not at the phone.
        public var prompt: String {
            switch self {
            case .getReady: "Sit normally and look at your monitor."
            case .rest: "Hold still."
            case .lean: "Lean from your hips straight toward your monitor, and hold. Keep your chair still."
            case .turn: "Sit back. Then slowly turn your head left and right, with your chin level."
            }
        }
    }

    public struct Capture: Equatable, Sendable {
        public var calibration: PhoneCalibration
        public var phoneOffset: Euler
        public var leanDistance: Double
        /// Tilt of the measured turn axis from upright; nil when not measured.
        public var turnTiltDegrees: Double?
    }

    public enum Event: Equatable, Sendable {
        case step(Step)
        case captured(Step)
        case finished(Result<Capture, CalibrationFailure>)
    }

    public private(set) var step = Step.getReady
    private let settings: CalibrationSettings
    private var window: StillnessWindow
    private var timer = StepTimer()
    private var isPaused = false
    private var p0 = Vec3.zero
    private var h0 = Quat.identity
    private var up = Vec3(0, 1, 0)
    private var pending: Capture?
    private var turn: TurnAxis
    private var leanDistance = 0.0

    /// `now` is on the same clock as the frames.
    public init(settings: CalibrationSettings, now: TimeInterval) {
        self.settings = settings
        window = StillnessWindow(length: settings.stillnessWindow)
        turn = TurnAxis(minTurnDegrees: settings.minTurnDegrees)
        timer.restart(at: now)
    }

    /// Feed one raw frame. After `.finished` the calibrator is spent.
    public mutating func push(_ f: TrackingFrame) -> [Event] {
        timer.advance(to: f.time, counting: f.faceFound || step == .getReady)
        isPaused = !f.faceFound && step != .getReady

        if step == .getReady {
            return timer.elapsed >= settings.startDelay ? [enter(.rest, at: f.time)] : []
        }
        if timer.elapsed >= settings.stepTimeout {
            return fail("Timed out: \(step.prompt.lowercasedFirst)")
        }
        guard f.faceFound else {
            // Positions while the face is lost are stale; start the stillness window over.
            window.reset()
            return []
        }
        window.push(f.time, position: f.position, rotation: f.rotation)
        let isStill = window.isFull && window.spread < settings.stillness

        switch step {
        case .getReady:
            return []
        case .rest:
            guard isStill else { return [] }
            p0 = window.meanPosition
            h0 = window.meanRotation
            up = f.up
            return [.captured(.rest), enter(.lean, at: f.time)]
        case .lean:
            leanDistance = simd_length(f.position - p0)
            let mean = window.meanPosition
            guard isStill, simd_length(mean - p0) >= settings.minLean else { return [] }
            // Fail now rather than after the head turn.
            switch HeadFrame.build(rest: p0, lean: mean, up: up, minLean: settings.minLean) {
            case .failure(let error):
                return fail(error.reason)
            case .success(let r):
                let capture = Capture(
                    calibration: PhoneCalibration(r: r, p0: p0, h0: h0, up: up),
                    phoneOffset: HeadFrame.phoneOffset(r),
                    leanDistance: simd_length(mean - p0))
                guard settings.measureTurnAxis else { return [.captured(.lean), .finished(.success(capture))] }
                pending = capture
                return [.captured(.lean), enter(.turn, at: f.time)]
            }
        case .turn:
            turn.push(h0.conjugate * f.rotation)
            guard turn.isDone, var capture = pending else { return [] }
            switch turn.result() {
            case .failure(let error):
                return fail(error.reason)
            case .success(let measured):
                capture.calibration.turnAxis = measured.axis
                capture.turnTiltDegrees = measured.tiltDegrees
                return [.captured(.turn), .finished(.success(capture))]
            }
        }
    }

    public var progress: CalibrationProgress {
        let limit = step == .getReady ? settings.startDelay : settings.stepTimeout
        let fraction: Double =
            switch step {
            case .getReady: timer.elapsed / max(settings.startDelay, 0.001)
            case .rest: window.spread.isFinite ? settings.stillness / max(window.spread, settings.stillness) : 0
            case .lean: leanDistance / settings.minLean
            case .turn: (min(turn.left, settings.minTurnDegrees) + min(turn.right, settings.minTurnDegrees))
                / (2 * settings.minTurnDegrees)
            }
        return CalibrationProgress(
            prompt: step.prompt,
            timeRemaining: max(0, limit - timer.elapsed),
            isPaused: isPaused,
            progress: min(1, max(0, fraction)),
            stepIndex: step.rawValue,
            stepCount: settings.measureTurnAxis ? 4 : 3)
    }

    private mutating func enter(_ next: Step, at t: TimeInterval) -> Event {
        step = next
        timer.restart(at: t)
        window.reset()
        return .step(next)
    }

    private func fail(_ reason: String) -> [Event] { [.finished(.failure(.init(reason: reason)))] }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
