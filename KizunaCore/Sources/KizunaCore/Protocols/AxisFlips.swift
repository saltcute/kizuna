/// Per-axis sign flips on top of a protocol's built-in mapping, so a wrong sign found in a live test
/// can be fixed from the settings.
public struct AxisFlips: Equatable, Sendable, Codable {
    public var posX = false
    public var posY = false
    public var posZ = false
    public var yaw = false
    public var pitch = false
    public var roll = false

    public init() {}

    public func apply(position: Vec3) -> Vec3 {
        position * Vec3(posX ? -1 : 1, posY ? -1 : 1, posZ ? -1 : 1)
    }

    public func apply(_ e: Euler) -> Euler {
        Euler(yaw: yaw ? -e.yaw : e.yaw, pitch: pitch ? -e.pitch : e.pitch, roll: roll ? -e.roll : e.roll)
    }
}
