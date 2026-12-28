import Foundation

/// The PC's side of both protocols, for `kizuna-sim receive`.
public actor PCReceiver {
    private nonisolated let queue = DispatchSerialQueue(label: "kizuna.receiver")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private struct Frame: Decodable {
        struct XYZ: Decodable { var x, y, z: Double }
        struct Entry: Decodable { var k: String; var v: Double }
        var FaceFound: Bool
        var Rotation, Position: XYZ
        var BlendShapes: [Entry]
    }

    private var vts: UDPSocket?
    private var vmc: UDPSocket?
    private var requests: Task<Void, Never>?
    private var vtsCount = 0
    private var vmcCount = 0
    private var lastFrame: Frame?
    private var bones: [String: Quat] = [:]
    private var shapes: [String: Float] = [:]

    public init() {}

    public func start(phone: String?, phonePort: UInt16, vmcPort: UInt16) throws {
        vmc = try UDPSocket(port: vmcPort, queue: queue) { [weak self] data, _ in
            self?.assumeIsolated { $0.receiveVMC(data) }
        }
        guard let phone else { return }
        guard let endpoint = Endpoint.resolve(phone, port: phonePort) else { throw SocketError(code: EHOSTUNREACH) }
        vts = try UDPSocket(port: 0, queue: queue) { [weak self] data, _ in
            self?.assumeIsolated { $0.receiveVTS(data) }
        }
        requests = Task { [weak self] in
            while !Task.isCancelled {
                await self?.request(endpoint)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// What arrived since the last call.
    public func report() -> String {
        defer { (vtsCount, vmcCount) = (0, 0) }
        func text(_ v: Double) -> String { String(format: "%.1f", v) }
        var parts: [String] = []
        if vts != nil {
            var line = "VTS \(vtsCount)/s"
            if let f = lastFrame {
                line += f.FaceFound ? "" : " (no face)"
                line += " rot \(text(f.Rotation.x)) \(text(f.Rotation.y)) \(text(f.Rotation.z))"
                line += " pos \(text(f.Position.x)) \(text(f.Position.y)) \(text(f.Position.z))"
                line += " " + strongest(f.BlendShapes.map { ($0.k, $0.v) })
            }
            parts.append(line)
        }
        var line = "VMC \(vmcCount)/s"
        for (name, q) in bones.sorted(by: { $0.key < $1.key }) {
            let v = q.vector
            line += " \(name) \(text(v.x * 100)) \(text(v.y * 100)) \(text(v.z * 100)) \(text(v.w * 100))"
        }
        if !shapes.isEmpty { line += " " + strongest(shapes.map { ($0.key, Double($0.value)) }) }
        parts.append(line)
        return parts.joined(separator: " | ")
    }

    private func strongest(_ shapes: [(String, Double)]) -> String {
        shapes.sorted { $0.1 > $1.1 }.prefix(3).map { "\($0.0)=\(String(format: "%.2f", $0.1))" }.joined(separator: " ")
    }

    private func request(_ phone: Endpoint) {
        guard let vts else { return }
        let json = #"{"messageType":"iOSTrackingDataRequest","time":3,"sentBy":"kizuna-sim","ports":[\#(vts.localPort)]}"#
        _ = vts.send(Data(json.utf8), to: phone)
    }

    private func receiveVTS(_ data: Data) {
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data) else { return }
        vtsCount += 1
        lastFrame = frame
    }

    private func receiveVMC(_ data: Data) {
        for message in OSC.decode(data) ?? [] {
            switch (message.address, message.arguments.first) {
            case ("/VMC/Ext/Blend/Apply", _):
                vmcCount += 1
            case ("/VMC/Ext/Blend/Val", .string(let name)):
                if case .float(let v)? = message.arguments.last { shapes[name] = v }
            case ("/VMC/Ext/Bone/Pos", .string(let name)):
                let v = message.arguments.dropFirst(4).map { if case .float(let f) = $0 { Double(f) } else { 0.0 } }
                if v.count == 4 { bones[name] = Quat(ix: v[0], iy: v[1], iz: v[2], r: v[3]) }
            default:
                break
            }
        }
    }
}
