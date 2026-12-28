import Foundation

public struct Settings: Equatable, Sendable, Codable {
    public var vts = VTSSettings()
    public var vmc = VMCSettings()
    public var calibration = CalibrationSettings()
    /// Fixes a wrong ARKit axis before the correction, which output flips can't do.
    public var inputFlips = AxisFlips()
    /// Swap the arms, in case a phone's camera pictures aren't mirrored like those seen so far.
    public var mirrorBody = false
    /// Send everything as a mirror image of the user.
    public var mirrorTracking = false
    /// Steadies the head and the gaze: 0 (off, exact passthrough) to 1. More is steadier but lags more.
    public var smoothing = 0.5
    /// How often to look for the body, times per second. A ceiling: a slow or hot phone does less.
    public var bodyRate = 30
    public static let bodyRates = 5...60
    /// Start a head calibration by keeping both eyes closed for two seconds.
    public var eyesClosedGesture = false
    /// Read calibration prompts aloud.
    public var speakPrompts = true

    /// The body only goes out over VMC.
    public var tracksBody: Bool { vmc.enabled && vmc.upperBody }

    public init() {}
}
