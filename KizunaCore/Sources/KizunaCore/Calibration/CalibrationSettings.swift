import Foundation

public struct CalibrationSettings: Equatable, Sendable, Codable {
    /// Time to put the phone down and sit back after pressing the button. The phone is on its stand
    /// and the user has to lean in to touch it, which would otherwise be captured as "rest".
    public var startDelay: TimeInterval = 4
    public var stepTimeout: TimeInterval = 15

    // Head
    /// Most the head may move (RMS, metres) over `stillnessWindow` to count as holding still.
    public var stillness = 0.004
    public var stillnessWindow: TimeInterval = 0.4
    /// Least distance (metres) that counts as a lean.
    public var minLean = 0.06
    /// Finish with a head turn that measures the axis the head turns about.
    public var measureTurnAxis = true
    /// How far to turn each way in that step, degrees.
    public var minTurnDegrees = 20.0
    /// Pitch the tracker adds per 10 cm of leaning toward the monitor, degrees. Set by eye: if the
    /// avatar looks down as you lean forward, lower it. Not measured, because single leans by one
    /// user ranged from 0.8° to 4.3° in the reference repo.
    public var leanPitchPer10cm = 0.0

    // Face
    /// Apply the saved face profile. Off = raw blendshapes.
    public var applyFaceProfile = true
    public var measureEyesWide = true
    /// How long an expression must be held.
    public var faceHold: TimeInterval = 1
    /// Most any blendshape may vary (standard deviation) over the hold.
    public var faceSteadiness = 0.04

    public init() {}
}

/// What a running calibration shows the user.
public struct CalibrationProgress: Equatable, Sendable {
    public var prompt: String
    public var timeRemaining: TimeInterval
    /// The face is lost, so the step timer is waiting.
    public var isPaused: Bool
    /// How far along the current step is, 0–1.
    public var progress: Double
    public var stepIndex: Int
    public var stepCount: Int
}

public struct CalibrationFailure: Error, Equatable, Sendable {
    public var reason: String
}

/// Counts down a step using frame times, and only while the face is tracked: with the face lost or
/// the stream stopped, the user can't do what the step asks.
struct StepTimer {
    private(set) var elapsed: TimeInterval = 0
    private var last: TimeInterval?

    /// A gap longer than this means the stream stopped; it doesn't count.
    private static let maxGap: TimeInterval = 0.5

    mutating func restart(at t: TimeInterval) {
        elapsed = 0
        last = t
    }

    mutating func advance(to t: TimeInterval, counting: Bool) {
        if let last, counting, t > last { elapsed += min(t - last, Self.maxGap) }
        last = t
    }
}
