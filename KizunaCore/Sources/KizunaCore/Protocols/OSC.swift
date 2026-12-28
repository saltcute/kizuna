import Foundation

/// Minimal OSC 1.0: string, float32 and int32 arguments, messages and "immediately" bundles.
public enum OSC {
    public enum Argument: Equatable, Sendable {
        case string(String)
        case float(Float)
        case int(Int32)
    }

    public struct Message: Equatable, Sendable {
        public var address: String
        public var arguments: [Argument]

        public init(_ address: String, _ arguments: [Argument] = []) {
            self.address = address
            self.arguments = arguments
        }
    }

    public static func encode(_ message: Message) -> Data {
        var tags = ","
        var body = Data()
        for argument in message.arguments {
            switch argument {
            case .string(let s):
                tags += "s"
                body.append(padded(s))
            case .float(let f):
                tags += "f"
                body.appendBigEndian(f.bitPattern)
            case .int(let i):
                tags += "i"
                body.appendBigEndian(UInt32(bitPattern: i))
            }
        }
        return padded(message.address) + padded(tags) + body
    }

    /// Pack messages, in order, into as few bundles as fit in `maxBytes` each. The VMC spec asks for
    /// bundles within 1500 bytes: a larger datagram is split by IP, and losing one piece on Wi-Fi
    /// loses them all.
    public static func bundles(_ messages: [Message], maxBytes: Int = 1400) -> [Data] {
        let header = padded("#bundle") + Data([0, 0, 0, 0, 0, 0, 0, 1])
        var out: [Data] = []
        var current = header
        for message in messages {
            let body = encode(message)
            if current.count > header.count && current.count + 4 + body.count > maxBytes {
                out.append(current)
                current = header
            }
            current.appendBigEndian(UInt32(body.count))
            current.append(body)
        }
        if current.count > header.count { out.append(current) }
        return out
    }

    /// Decode a bundle or a single message; nil when malformed. Used by the tests and kizuna-sim.
    public static func decode(_ data: Data) -> [Message]? {
        var reader = Reader(bytes: [UInt8](data))
        guard data.starts(with: Data("#bundle\0".utf8)) else { return reader.message().map { [$0] } }
        reader.offset = 16
        var out: [Message] = []
        while reader.offset < reader.bytes.count {
            guard let size = reader.word(), reader.offset + Int(size) <= reader.bytes.count else { return nil }
            var inner = Reader(bytes: Array(reader.bytes[reader.offset..<reader.offset + Int(size)]))
            guard let message = inner.message() else { return nil }
            out.append(message)
            reader.offset += Int(size)
        }
        return out
    }

    /// NUL-terminated and padded to a multiple of four.
    private static func padded(_ s: String) -> Data {
        var data = Data(s.utf8)
        data.append(contentsOf: [UInt8](repeating: 0, count: 4 - data.count % 4))
        return data
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func word() -> UInt32? {
            guard offset + 4 <= bytes.count else { return nil }
            defer { offset += 4 }
            return bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }

        mutating func string() -> String? {
            guard offset < bytes.count, let end = bytes[offset...].firstIndex(of: 0) else { return nil }
            defer { offset = (end / 4 + 1) * 4 }
            return String(decoding: bytes[offset..<end], as: UTF8.self)
        }

        mutating func message() -> Message? {
            guard let address = string(), let tags = string(), tags.hasPrefix(",") else { return nil }
            var arguments: [Argument] = []
            for tag in tags.dropFirst() {
                switch tag {
                case "s":
                    guard let s = string() else { return nil }
                    arguments.append(.string(s))
                case "f":
                    guard let w = word() else { return nil }
                    arguments.append(.float(Float(bitPattern: w)))
                case "i":
                    guard let w = word() else { return nil }
                    arguments.append(.int(Int32(bitPattern: w)))
                default:
                    return nil
                }
            }
            return Message(address, arguments)
        }
    }
}

extension Data {
    fileprivate mutating func appendBigEndian(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
