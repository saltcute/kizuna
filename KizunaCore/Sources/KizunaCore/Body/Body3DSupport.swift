import Foundation

/// Whether Vision's 3D body request works on this phone. It has no way to ask, and on an iPhone XR it
/// just never finds anybody, so this is learned from use. An iOS update may change it.
public struct Body3DSupport: Equatable, Sendable, Codable {
    public var works: Bool
    /// The iOS version it was seen with.
    public var system: String

    public init(works: Bool, system: String) {
        self.works = works
        self.system = system
    }

    /// iPhone XR, XS and XS Max: the A12 chip. Only the XR was tried.
    private static let suspects = "iPhone11,"

    /// Whether to warn before body tracking is used.
    /// - Parameters:
    ///   - learned: from an earlier use, if any.
    ///   - model: such as `iPhone11,8`.
    public static func isLimited(_ learned: Body3DSupport?, model: String, system: String) -> Bool {
        if let learned, learned.system == system { return !learned.works }
        return model.hasPrefix(suspects)
    }
}
