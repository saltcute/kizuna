import Foundation

/// Guided capture of the user's own expression range: relaxed face → eyes closed → eyes wide. Each
/// expression is captured once it has been held steady. A timeout in the optional last step still
/// saves the profile, since the relaxed face and the blink range matter most.
public struct FaceCalibrator: Sendable {
    public enum Step: Int, CaseIterable, Sendable {
        case getReady, neutral, eyesClosed, eyesWide

        public var prompt: String {
            switch self {
            case .getReady: "Relax your face and look at your monitor."
            case .neutral: "Hold that relaxed face, eyes open normally."
            case .eyesClosed: "Close your eyes gently, and keep them closed until the beep."
            case .eyesWide: "Open your eyes as wide as you can, and hold."
            }
        }
    }

    public enum Event: Equatable, Sendable {
        case step(Step)
        case captured(Step)
        case finished(Result<FaceProfile, CalibrationFailure>)
    }

    /// How far above rest each eye must go for the eye steps to count.
    static let closedDelta = 0.25
    static let wideDelta = 0.1
    /// A steady face with blinks above this is a closed-eyes face, not a relaxed one.
    static let neutralMaxBlink = 0.5

    private static let blink: [BlendShape] = [.eyeBlinkLeft, .eyeBlinkRight]
    private static let wide: [BlendShape] = [.eyeWideLeft, .eyeWideRight]
    private static let calibrated = BlendShape.allCases.filter { !$0.isGaze }

    public private(set) var step = Step.getReady
    private let settings: CalibrationSettings
    private var window: BlendShapeWindow
    private var timer = StepTimer()
    private var isPaused = false
    private var live = BlendShapes()
    private var neutral = BlendShapes()
    private var tops: [BlendShape: Double] = [:]

    public init(settings: CalibrationSettings, now: TimeInterval) {
        self.settings = settings
        window = BlendShapeWindow(length: settings.faceHold)
        timer.restart(at: now)
    }

    /// Feed one raw frame. `date` stamps the finished profile.
    public mutating func push(_ f: TrackingFrame, date: Date = .now) -> [Event] {
        timer.advance(to: f.time, counting: f.faceFound || step == .getReady)
        isPaused = !f.faceFound && step != .getReady

        if step == .getReady {
            return timer.elapsed >= settings.startDelay ? [enter(.neutral, at: f.time)] : []
        }
        if timer.elapsed >= settings.stepTimeout {
            if step == .eyesWide { return [finish(eyesWide: false, date: date)] }
            return [.finished(.failure(.init(reason: "Timed out: \(step.prompt.lowercasedFirst)")))]
        }
        guard f.faceFound else {
            window.reset()
            return []
        }
        live = f.blendShapes
        window.push(f.time, f.blendShapes)
        guard window.isFull else { return [] }

        switch step {
        case .getReady:
            return []
        case .neutral:
            guard window.spread(of: Self.calibrated) < settings.faceSteadiness else { return [] }
            let mean = window.mean
            guard Self.blink.allSatisfy({ mean[$0] <= Self.neutralMaxBlink }) else { return [] }
            neutral = mean
            return [.captured(.neutral), enter(.eyesClosed, at: f.time)]
        case .eyesClosed:
            guard capture(Self.blink, above: Self.closedDelta) else { return [] }
            guard settings.measureEyesWide else {
                return [.captured(.eyesClosed), finish(eyesWide: false, date: date)]
            }
            return [.captured(.eyesClosed), enter(.eyesWide, at: f.time)]
        case .eyesWide:
            guard capture(Self.wide, above: Self.wideDelta) else { return [] }
            return [.captured(.eyesWide), finish(eyesWide: true, date: date)]
        }
    }

    public var progress: CalibrationProgress {
        let limit = step == .getReady ? settings.startDelay : settings.stepTimeout
        let fraction: Double =
            switch step {
            case .getReady: timer.elapsed / max(settings.startDelay, 0.001)
            case .neutral: 0
            case .eyesClosed: reach(Self.blink, Self.closedDelta)
            case .eyesWide: reach(Self.wide, Self.wideDelta)
            }
        return CalibrationProgress(
            prompt: step.prompt,
            timeRemaining: max(0, limit - timer.elapsed),
            isPaused: isPaused,
            progress: min(1, max(0, fraction)),
            stepIndex: step.rawValue,
            stepCount: settings.measureEyesWide ? 4 : 3)
    }

    /// How close the lagging eye is to the level the step needs.
    private func reach(_ shapes: [BlendShape], _ delta: Double) -> Double {
        shapes.map { (live[$0] - neutral[$0]) / delta }.min() ?? 0
    }

    /// Take the window's mean as the top of these shapes, if held steady and far enough above rest.
    private mutating func capture(_ shapes: [BlendShape], above delta: Double) -> Bool {
        guard window.spread(of: shapes) < settings.faceSteadiness else { return false }
        let mean = window.mean
        guard shapes.allSatisfy({ mean[$0] >= neutral[$0] + delta }) else { return false }
        for shape in shapes { tops[shape] = mean[shape] }
        return true
    }

    private func finish(eyesWide: Bool, date: Date) -> Event {
        .finished(.success(FaceProfile(
            neutral: neutral, tops: tops, measured: .init(eyesClosed: true, eyesWide: eyesWide), createdAt: date)))
    }

    private mutating func enter(_ next: Step, at t: TimeInterval) -> Event {
        step = next
        timer.restart(at: t)
        window.reset()
        return .step(next)
    }
}
