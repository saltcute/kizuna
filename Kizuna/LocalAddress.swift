import Darwin
import Foundation

enum LocalAddress {
    /// The phone's Wi-Fi address, which the user types into the PC app.
    static func wifi() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let address = entry.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET), String(cString: entry.ifa_name) == "en0"
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            return String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        }
        return nil
    }

    /// Bring up iOS's Local Network question now, rather than when the PC first connects and the
    /// user is looking at the monitor. There is no API for it; connecting a UDP socket to a local
    /// address is Apple's suggestion (TN3179). It sends nothing.
    static func askForAccess() {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return }
        defer { freeifaddrs(list) }
        for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let address = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_BROADCAST) != 0,
                address.pointee.sa_family == UInt8(AF_INET6)
            else { continue }
            var target = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
            let isLinkLocal = withUnsafeBytes(of: target.sin6_addr) { $0[0] == 0xFE && $0[1] & 0xC0 == 0x80 }
            guard isLinkLocal else { continue }
            // Some other host on the same link; it doesn't have to exist.
            withUnsafeMutableBytes(of: &target.sin6_addr) { bytes in
                for i in 8..<16 { bytes[i] = .random(in: 0...255) }
            }
            target.sin6_port = UInt16(9).bigEndian
            let fd = socket(AF_INET6, SOCK_DGRAM, 0)
            guard fd >= 0 else { continue }
            _ = withUnsafePointer(to: &target) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
            close(fd)
        }
    }
}
