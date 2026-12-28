import Foundation

public struct Settings: Equatable, Sendable, Codable {
    public var vts = VTSSettings()
    public var vmc = VMCSettings()
    public var calibration = CalibrationSettings()
    /// Fixes a wrong ARKit axis before the correction, which output flips can't do.
    public var inputFlips = AxisFlips()
    /// The body detector sees a mirrored picture: swap the arms. Whether ARKit's front camera
    /// pictures are mirrored needs a live test.
    public var mirrorBody = false
    /// Start a head calibration by keeping both eyes closed for two seconds.
    public var eyesClosedGesture = false
    /// Read calibration prompts aloud.
    public var speakPrompts = true

    public init() {}
}
