import Darwin
import Foundation

enum LocalAddress {
    struct Entry: Hashable {
        /// Of the network interface, such as "en0".
        var interface: String
        var address: String

        /// Apple documents no names; these are what iPhones use.
        var network: String {
            switch interface {
            case "en0": "Wi-Fi"
            case let i where i.hasPrefix("bridge"): "Personal Hotspot"
            case let i where i.hasPrefix("pdp_ip"): "Cellular"
            case let i where i.hasPrefix("utun") || i.hasPrefix("ipsec"): "VPN"
            default: interface
            }
        }
    }

    /// All IPv4 addresses, because Kizuna only talks IPv4. The one for the PC app comes first.
    static func all() -> [Entry] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [Entry] = []
        for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let address = entry.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET), entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            found.append(Entry(interface: String(cString: entry.ifa_name), address: text))
        }
        return found.filter { $0.interface == "en0" } + found.filter { $0.interface != "en0" }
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
