import Foundation

/// How the camera takes its pictures, which tells how much light there is.
public struct CameraLight: Equatable, Sendable {
    /// Amplification. High in the dark, and then the picture is grainy.
    public var iso: Double
    /// Seconds per picture. Never longer than a frame, so in the dark only the ISO is left to rise.
    public var exposure: TimeInterval

    public init(iso: Double, exposure: TimeInterval) {
        self.iso = iso
        self.exposure = exposure
    }
}

/// Notices when it is so dark that ARKit's head pose gets shaky (measured in docs/protocols.md).
public struct LowLightDetector: Sendable {
    /// Up to this the light is good.
    public static let targetISO = 800.0
    /// Above this it is too dark. The gap to the target keeps the warning from flickering.
    static let darkISO = 1000.0
    /// How long either must last, so that a passing shadow or the camera's start doesn't count.
    static let patience: TimeInterval = 3

    private(set) var isDark = false
    private var changingSince: TimeInterval?

    mutating func push(_ light: CameraLight?, at now: TimeInterval) {
        guard let light, isDark ? light.iso <= Self.targetISO : light.iso > Self.darkISO else {
            changingSince = nil
            return
        }
        let since = changingSince ?? now
        changingSince = since
        guard now - since >= Self.patience else { return }
        isDark.toggle()
        changingSince = nil
    }
}
