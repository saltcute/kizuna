import Foundation

/// A saved calibration for one phone position, e.g. "Desk left".
public struct Placement: Equatable, Sendable, Codable, Identifiable {
    public var name: String
    public var calibration: PhoneCalibration
    /// Nil until calibrated.
    public var calibratedAt: Date?
    public var id: String { name }

    public init(name: String, calibration: PhoneCalibration = .identity, calibratedAt: Date? = nil) {
        self.name = name
        self.calibration = calibration
        self.calibratedAt = calibratedAt
    }
}

public struct PlacementError: Error, Equatable, Sendable, LocalizedError {
    public var reason: String
    public var errorDescription: String? { reason }
}

/// Never empty, and `active` always names one of the placements.
public struct PlacementList: Equatable, Sendable, Codable {
    public private(set) var activeName: String
    public private(set) var placements: [Placement]

    public init() {
        placements = [Placement(name: "Default")]
        activeName = "Default"
    }

    public var active: Placement { placements.first { $0.name == activeName } ?? placements[0] }

    public mutating func select(_ name: String) {
        if placements.contains(where: { $0.name == name }) { activeName = name }
    }

    /// Store a new calibration in the active placement.
    public mutating func calibrateActive(_ calibration: PhoneCalibration, at date: Date) {
        guard let i = placements.firstIndex(where: { $0.name == active.name }) else { return }
        placements[i].calibration = calibration
        placements[i].calibratedAt = date
    }

    /// Add an uncalibrated placement and make it active.
    public mutating func add(_ name: String) throws(PlacementError) {
        let name = try checked(name)
        placements.append(Placement(name: name))
        activeName = name
    }

    public mutating func rename(_ from: String, to: String) throws(PlacementError) {
        guard let i = placements.firstIndex(where: { $0.name == from }) else { return }
        if to.trimmingCharacters(in: .whitespacesAndNewlines) == from { return }
        let to = try checked(to)
        placements[i].name = to
        if activeName == from { activeName = to }
    }

    public mutating func delete(_ name: String) {
        placements.removeAll { $0.name == name }
        if placements.isEmpty { self = PlacementList() }
        if activeName == name { activeName = placements[0].name }
    }

    private func checked(_ name: String) throws(PlacementError) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { throw PlacementError(reason: "Enter a name.") }
        if placements.contains(where: { $0.name == name }) {
            throw PlacementError(reason: "“\(name)” already exists.")
        }
        return name
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeName = try c.decode(String.self, forKey: .activeName)
        placements = try c.decode([Placement].self, forKey: .placements)
        guard let first = placements.first else {
            self = PlacementList()
            return
        }
        if !placements.contains(where: { $0.name == activeName }) { activeName = first.name }
    }
}

/// JSON files in one directory.
public struct Storage: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public static func inApplicationSupport() -> Storage {
        Storage(directory: URL.applicationSupportDirectory.appending(path: "Kizuna"))
    }

    public func save(_ value: some Encodable, as name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url(name), options: .atomic)
    }

    public func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    /// Nil when there is no such file. A file that can't be read is set aside, not overwritten.
    public func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        setAside(name)
        return nil
    }

    /// Like `load`, but keys missing from the file keep their value from `defaults`, so settings
    /// survive an update that adds one.
    public func load<T: Codable>(_ name: String, over defaults: T) -> T {
        guard let data = try? Data(contentsOf: url(name)) else { return defaults }
        if let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)),
            let saved = try? JSONSerialization.jsonObject(with: data),
            let merged = try? JSONSerialization.data(withJSONObject: Self.merge(base, saved)),
            let value = try? JSONDecoder().decode(T.self, from: merged)
        {
            return value
        }
        setAside(name)
        return defaults
    }

    private static func merge(_ base: Any, _ over: Any) -> Any {
        guard let base = base as? [String: Any], let over = over as? [String: Any] else { return over }
        return base.merging(over) { merge($0, $1) }
    }

    private func url(_ name: String) -> URL { directory.appending(path: "\(name).json") }

    private func setAside(_ name: String) {
        let backup = directory.appending(path: "\(name).unreadable.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: url(name), to: backup)
    }
}
