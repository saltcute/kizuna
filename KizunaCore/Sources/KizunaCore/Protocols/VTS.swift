import Foundation

public struct VTSSettings: Equatable, Sendable, Codable {
    public var enabled = true
    /// UDP port to answer requests on. Receiving apps expect 21412.
    public var port: UInt16 = VTS.defaultPort
    /// Multiplies the sent head position.
    public var positionScale = 1.0
    public var flips = AxisFlips()

    public init() {}
}

/// The VTube Studio iPhone app's UDP protocol for third-party PC clients
/// (https://github.com/DenchiSoft/VTubeStudioBlendshapeUDPReceiverTest). The PC sends a request to
/// phone:21412 about once a second; the phone streams one JSON object per frame to the sender's IP
/// on each listed port until the request runs out.
public enum VTS {
    public static let defaultPort: UInt16 = 21412

    public struct Request: Equatable, Sendable {
        public var seconds: TimeInterval
        public var sentBy: String
        public var ports: [UInt16]

        /// Nil for anything that is not a valid request.
        public init?(_ data: Data) {
            struct Wire: Decodable {
                var messageType: String
                var time: Double?
                var sentBy: String?
                var ports: [Int]
            }
            guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
                wire.messageType == "iOSTrackingDataRequest",
                (1...32).contains(wire.ports.count)
            else { return nil }
            let valid = wire.ports.compactMap(UInt16.init(exactly:)).filter { $0 > 0 }
            guard valid.count == wire.ports.count else { return nil }
            ports = valid
            seconds = min(10, max(0.5, wire.time ?? 2))
            sentBy = String((wire.sentBy ?? "").prefix(64))
        }
    }

    /// VTS position unit: about 10 cm. The reference repo measured `Position.z` ≈ 7 at normal
    /// sitting distance from the real app; the exact factor is not known.
    static let unitsPerMetre = 10.0

    /// Rotation is in degrees: x = −yaw, y = −pitch, z = roll (VTube Studio's FaceAngleX/Y/Z).
    /// Position x is mirrored, like a selfie view. Roll and position y/z are UNVERIFIED; see
    /// docs/protocols.md before changing a sign.
    ///
    /// Left and right of the face are swapped: receivers expect ARKit's own names, which are those of
    /// the mirrored face, and swap them back.
    public static func encode(_ frame: OutputFrame, settings: VTSSettings, date: Date = .now) -> Data {
        let r = settings.flips.apply(Euler(frame.pose.rotation))
        let p = settings.flips.apply(position: frame.pose.position) * unitsPerMetre * settings.positionScale
        // Built by hand: this runs 60 times a second, and JSONEncoder writes every digit of a
        // Double, which would double the datagram.
        var json = "{\"Timestamp\":\(Int64(date.timeIntervalSince1970 * 1000)),\"Hotkey\":-1,"
        json += "\"FaceFound\":\(frame.faceFound),"
        json += "\"Rotation\":\(xyz(-r.yaw, -r.pitch, r.roll)),"
        json += "\"Position\":\(xyz(-p.x, p.y, p.z)),"
        json += "\"EyeLeft\":\(eye(frame.rightEye)),\"EyeRight\":\(eye(frame.leftEye)),\"BlendShapes\":["
        for (i, shape) in BlendShape.allCases.enumerated() {
            if i > 0 { json += "," }
            json += "{\"k\":\"\(shape.pascalName)\",\"v\":\(number(frame.blendShapes[shape.mirrored]))}"
        }
        json += "]}"
        return Data(json.utf8)
    }

    /// UNVERIFIED: the protocol only says "eye rotation". Sent as degrees, x = up/down (down
    /// positive) and y = sideways (toward the user's right positive), as Unity would.
    private static func eye(_ q: Quat) -> String {
        let e = Euler(q)
        return xyz(-e.pitch, -e.yaw, 0)
    }

    private static func xyz(_ x: Double, _ y: Double, _ z: Double) -> String {
        "{\"x\":\(number(x)),\"y\":\(number(y)),\"z\":\(number(z))}"
    }

    /// Four decimals. JSON has no NaN, and one would make the receiver drop the whole frame.
    private static func number(_ v: Double) -> String {
        v.isFinite ? "\((v * 1e4).rounded() / 1e4)" : "0.0"
    }
}
