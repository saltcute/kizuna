import Darwin
import Foundation

/// An IPv4 destination.
public struct Endpoint: Hashable, Sendable, CustomStringConvertible {
    var address: in_addr_t
    public var port: UInt16

    /// `host` must be a dotted address.
    public init?(ip host: String, port: UInt16) {
        var a = in_addr()
        guard port > 0, inet_pton(AF_INET, host, &a) == 1 else { return nil }
        address = a.s_addr
        self.port = port
    }

    init(_ sa: sockaddr_in) {
        address = sa.sin_addr.s_addr
        port = UInt16(bigEndian: sa.sin_port)
    }

    /// Accepts names such as `desktop.local`. Blocks while looking them up.
    public static func resolve(_ host: String, port: UInt16) -> Endpoint? {
        let host = host.trimmingCharacters(in: .whitespaces)
        if let endpoint = Endpoint(ip: host, port: port) { return endpoint }
        guard !host.isEmpty, port > 0 else { return nil }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        var endpoint = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { Endpoint($0.pointee) }
        endpoint.port = port
        return endpoint
    }

    public var ip: String {
        var a = in_addr(s_addr: address)
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &a, &buffer, socklen_t(INET_ADDRSTRLEN))
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    public var description: String { "\(ip):\(port)" }

    var sockaddr: sockaddr_in {
        var sa = sockaddr_in()
        sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        sa.sin_family = sa_family_t(AF_INET)
        sa.sin_port = port.bigEndian
        sa.sin_addr.s_addr = address
        return sa
    }
}

public struct SocketError: Error, Equatable, Sendable, CustomStringConvertible {
    public var code: Int32
    public var description: String { String(cString: strerror(code)) }
}

/// A non-blocking IPv4 UDP socket. BSD sockets rather than Network.framework, because the VTS
/// protocol answers on different ports than it was asked from, all from one local port.
final class UDPSocket {
    private let fd: Int32
    private let source: DispatchSourceRead?
    private let closed = DispatchGroup()

    /// Port 0 picks a free one. `onReceive` runs on `queue`.
    init(port: UInt16, queue: DispatchQueue, onReceive: (@Sendable (Data, Endpoint) -> Void)? = nil)
        throws(SocketError)
    {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw SocketError(code: errno) }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = port.bigEndian
        local.sin_addr.s_addr = INADDR_ANY
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw SocketError(code: code)
        }
        self.fd = fd
        guard let onReceive else {
            source = nil
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            while let (data, from) = Self.receive(fd) { onReceive(data, from) }
        }
        // The descriptor may only be closed once the source is done with it.
        closed.enter()
        source.setCancelHandler { [closed] in
            Darwin.close(fd)
            closed.leave()
        }
        source.activate()
        self.source = source
    }

    deinit {
        if let source { source.cancel() } else { Darwin.close(fd) }
    }

    /// Stop receiving. `done` runs, on any thread, once the port is free again.
    func close(_ done: @escaping @Sendable () -> Void) {
        source?.cancel()
        closed.notify(queue: .global(), execute: done)
    }

    var localPort: UInt16 {
        var sa = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &sa) {
            _ = $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return UInt16(bigEndian: sa.sin_port)
    }

    /// Frames are dropped rather than queued when the network is busy; only real errors come back.
    func send(_ data: Data, to endpoint: Endpoint) -> SocketError? {
        var sa = endpoint.sockaddr
        let sent = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &sa) {
                $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) {
                    sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent < 0 else { return nil }
        let code = errno
        return code == EAGAIN || code == ENOBUFS ? nil : SocketError(code: code)
    }

    private static func receive(_ fd: Int32) -> (Data, Endpoint)? {
        var buffer = [UInt8](repeating: 0, count: 65536)
        var sa = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let n = withUnsafeMutablePointer(to: &sa) {
            $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) {
                recvfrom(fd, &buffer, buffer.count, 0, $0, &length)
            }
        }
        return n >= 0 ? (Data(buffer[0..<n]), Endpoint(sa)) : nil
    }
}
