import Foundation

/// What an output is doing, for the UI.
public struct OutputStatus: Equatable, Sendable {
    /// Where frames are going right now.
    public var destinations: [String] = []
    public var error: String?

    public init(destinations: [String] = [], error: String? = nil) {
        self.destinations = destinations
        self.error = error
    }

    static func message(for error: SocketError) -> String {
        switch error.code {
        // What iOS returns when Local Network access is off for the app.
        case EHOSTUNREACH, EPERM:
            "Can't reach the PC. Check Settings → Privacy & Security → Local Network, and that both are on the same Wi-Fi."
        case EADDRINUSE: "The port is in use by another app, perhaps VTube Studio."
        default: error.description
        }
    }
}

/// Who asked for the VTS stream, and until when.
struct VTSPeers {
    /// More than any real setup, and keeps a confused client from making the phone flood the LAN.
    static let limit = 32

    private var expiry: [Endpoint: TimeInterval] = [:]

    mutating func accept(_ request: VTS.Request, from sender: Endpoint, at now: TimeInterval) {
        for port in request.ports {
            var endpoint = sender
            endpoint.port = port
            if expiry[endpoint] == nil && expiry.count >= Self.limit { continue }
            expiry[endpoint] = now + request.seconds
        }
    }

    mutating func active(at now: TimeInterval) -> [Endpoint] {
        expiry = expiry.filter { $0.value >= now }
        return expiry.keys.sorted { $0.description < $1.description }
    }
}

/// Answers `iOSTrackingDataRequest`s like the VTube Studio iPhone app and streams to whoever asked.
/// Confined to the engine's queue.
final class VTSSender {
    var settings: VTSSettings
    private let socket: UDPSocket
    private var peers = VTSPeers()
    private(set) var status = OutputStatus()

    /// `onRequest` runs on `queue`; pass what it gets to `receive`.
    init(
        settings: VTSSettings, queue: DispatchQueue, onRequest: @escaping @Sendable (Data, Endpoint) -> Void
    ) throws(SocketError) {
        self.settings = settings
        socket = try UDPSocket(port: settings.port, queue: queue, onReceive: onRequest)
    }

    func close(_ done: @escaping @Sendable () -> Void) { socket.close(done) }

    func receive(_ data: Data, from sender: Endpoint, at now: TimeInterval) {
        guard let request = VTS.Request(data) else { return }
        peers.accept(request, from: sender, at: now)
    }

    func send(_ frame: OutputFrame, at now: TimeInterval) {
        let active = peers.active(at: now)
        status = OutputStatus(destinations: active.map(\.description))
        guard !active.isEmpty else { return }
        let data = VTS.encode(frame, settings: settings)
        for peer in active {
            if let error = socket.send(data, to: peer) { status.error = OutputStatus.message(for: error) }
        }
    }
}

/// Streams VMC to a fixed address. Confined to the engine's queue.
final class VMCSender {
    var settings: VMCSettings
    private let destination: Endpoint
    private let socket: UDPSocket
    private(set) var status: OutputStatus

    init(settings: VMCSettings, destination: Endpoint, queue: DispatchQueue) throws(SocketError) {
        self.settings = settings
        self.destination = destination
        socket = try UDPSocket(port: 0, queue: queue)
        status = OutputStatus(destinations: [destination.description])
    }

    func send(_ frame: OutputFrame) {
        status.error = nil
        for bundle in OSC.bundles(VMC.messages(frame, settings: settings)) {
            if let error = socket.send(bundle, to: destination) { status.error = OutputStatus.message(for: error) }
        }
    }
}
