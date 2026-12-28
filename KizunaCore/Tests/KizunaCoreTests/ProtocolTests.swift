import Foundation
import simd
import Testing

@testable import KizunaCore

func outputFrame(
    rotation: Euler = Euler(), user: Vec3 = .zero, position: Vec3 = Vec3(0, 0, 0.5), calibrated: Bool = true,
    faceFound: Bool = true, shapes: [BlendShape: Double] = [:], body: UpperBody? = nil
) -> OutputFrame {
    OutputFrame(
        time: 12.5, faceFound: faceFound,
        pose: CorrectedPose(userPosition: user, position: position, rotation: rotation.quaternion),
        isCalibrated: calibrated, leftEye: .identity, rightEye: .identity, blendShapes: BlendShapes(shapes),
        body: body)
}

struct NameTests {
    @Test func thereAreFiftyTwoShapes() {
        #expect(BlendShape.allCases.count == 52)
        #expect(BlendShape.eyeBlinkLeft.pascalName == "EyeBlinkLeft")
        #expect(BlendShape.tongueOut.pascalName == "TongueOut")
        #expect(BlendShape.allCases.filter(\.isGaze).count == 8)
    }
}

struct VTSTests {
    func request(_ json: String) -> VTS.Request? { VTS.Request(Data(json.utf8)) }

    @Test func parsesTheDocumentedRequest() throws {
        let r = try #require(request(
            #"{"messageType":"iOSTrackingDataRequest","time":2.5,"sentBy":"MyApp","ports":[11125,11126]}"#))
        #expect(r.seconds == 2.5 && r.sentBy == "MyApp" && r.ports == [11125, 11126])
    }

    @Test func clampsTheTimeAndRejectsBadRequests() {
        #expect(request(#"{"messageType":"iOSTrackingDataRequest","time":99,"ports":[1]}"#)?.seconds == 10)
        #expect(request(#"{"messageType":"other","time":1,"ports":[1]}"#) == nil)
        #expect(request(#"{"messageType":"iOSTrackingDataRequest","time":1,"ports":[]}"#) == nil)
        #expect(request(#"{"messageType":"iOSTrackingDataRequest","time":1,"ports":[70000]}"#) == nil)
        #expect(request("not json") == nil)
    }

    /// The receiving side, with the field names and types of DenchiSoft's receiver.
    struct Received: Decodable {
        struct XYZ: Decodable { var x, y, z: Double }
        struct Entry: Decodable { var k: String; var v: Double }
        var Timestamp: Int64
        var Hotkey: Int
        var FaceFound: Bool
        var Rotation, Position, EyeLeft, EyeRight: XYZ
        var BlendShapes: [Entry]
    }

    @Test func encodesEveryFieldAReceiverReads() throws {
        let data = VTS.encode(
            outputFrame(rotation: Euler(yaw: 1, pitch: 2, roll: 3), position: Vec3(0.1, 0.2, 0.5),
                shapes: [.eyeBlinkLeft: 0.5, .jawOpen: .nan]),
            settings: VTSSettings(), date: Date(timeIntervalSince1970: 1.5))
        let f = try JSONDecoder().decode(Received.self, from: data)
        #expect(f.Timestamp == 1500 && f.Hotkey == -1 && f.FaceFound)
        expectClose(Vec3(f.Rotation.x, f.Rotation.y, f.Rotation.z), Vec3(-1, -2, 3), 1e-3)
        expectClose(Vec3(f.Position.x, f.Position.y, f.Position.z), Vec3(-1, 2, 5), 1e-3)
        #expect(f.BlendShapes.map(\.k) == BlendShape.allCases.map(\.pascalName))
        // ARKit's name for the user's left eye.
        #expect(f.BlendShapes.filter { $0.v != 0 }.map(\.k) == ["EyeBlinkRight"])
        #expect(f.BlendShapes[BlendShape.eyeBlinkRight.index].v == 0.5)
        #expect(f.BlendShapes[BlendShape.jawOpen.index].v == 0)
    }

    @Test func theSidesOfTheFaceAreARKits() throws {
        var frame = outputFrame(shapes: [.mouthLeft: 0.3, .jawRight: 0.6])
        frame.leftEye = Euler(yaw: 10).quaternion
        let f = try JSONDecoder().decode(Received.self, from: VTS.encode(frame, settings: VTSSettings()))
        let sent = Dictionary(uniqueKeysWithValues: f.BlendShapes.filter { $0.v != 0 }.map { ($0.k, $0.v) })
        #expect(sent == ["MouthRight": 0.3, "JawLeft": 0.6])
        expectClose(f.EyeRight.y, -10, 1e-3)
        expectClose(f.EyeLeft.y, 0, 1e-3)
    }

    @Test func headMappingMatchesTheReference() throws {
        for c in try ReferenceTests.load().corrections {
            var frame = outputFrame()
            frame.pose = CorrectedPose(userPosition: .zero, position: c.phonePos, rotation: Quat(vector: c.phoneRot))
            let f = try JSONDecoder().decode(Received.self, from: VTS.encode(frame, settings: VTSSettings()))
            expectClose(Vec3(f.Rotation.x, f.Rotation.y, f.Rotation.z),
                Vec3(c.vts.Rotation.x, c.vts.Rotation.y, c.vts.Rotation.z), 1e-3)
            expectClose(Vec3(f.Position.x, f.Position.y, f.Position.z),
                Vec3(c.vts.Position.x, c.vts.Position.y, c.vts.Position.z), 1e-3)
        }
    }

    @Test func flipsAndScaleApply() throws {
        var settings = VTSSettings()
        settings.flips.yaw = true
        settings.flips.posX = true
        settings.positionScale = 0.5
        let data = VTS.encode(outputFrame(rotation: Euler(yaw: 10), position: Vec3(0.1, 0, 0.5)), settings: settings)
        let f = try JSONDecoder().decode(Received.self, from: data)
        expectClose(f.Rotation.x, 10, 1e-3)
        expectClose(f.Position.x, 0.5, 1e-3)
        expectClose(f.Position.z, 2.5, 1e-3)
    }

    @Test func peersExpireAndAreLimited() throws {
        var peers = VTSPeers()
        let pc = try #require(Endpoint(ip: "192.168.1.5", port: 50000))
        let r = try #require(request(
            #"{"messageType":"iOSTrackingDataRequest","time":2,"sentBy":"VNyan","ports":[11125]}"#))
        peers.accept(r, from: pc, at: 10)
        // The reply goes to the listed port, not to the one the request came from.
        #expect(peers.active(at: 11.9).map(\.description) == ["192.168.1.5:11125"])
        #expect(peers.active(at: 12.1).isEmpty)
        var many = r
        many.ports = (1...32).map { $0 }
        peers.accept(many, from: pc, at: 20)
        peers.accept(many, from: try #require(Endpoint(ip: "192.168.1.6", port: 1)), at: 20)
        #expect(peers.active(at: 20).count == VTSPeers.limit)
    }
}

struct OSCTests {
    @Test func bundleBytesMatchTheReference() throws {
        let bundles = OSC.bundles([
            .init("/VMC/Ext/OK", [.int(1)]),
            .init("/VMC/Ext/Blend/Val", [.string("EyeBlinkLeft"), .float(0.5)]),
            .init("/VMC/Ext/Blend/Apply"),
            .init("/VMC/Ext/Bone/Pos", [
                .string("Head"), .float(0), .float(0), .float(0), .float(0.1), .float(-0.2), .float(0.3), .float(0.9),
            ]),
        ])
        #expect(bundles == [try ReferenceTests.load().osc])
    }

    @Test func stringsWhoseLengthIsAMultipleOfFourStillEndInNUL() {
        let data = OSC.encode(.init("/abc", [.string("Head")]))
        #expect(data.count == 8 + 4 + 8)
        #expect(OSC.decode(data) == [.init("/abc", [.string("Head")])])
    }

    @Test func truncatedPacketsAreRejected() {
        let data = OSC.bundles([.init("/a", [.string("Head"), .float(1)])])[0]
        for n in 17..<data.count { #expect(OSC.decode(data.prefix(n)) == nil) }
    }
}

struct VMCTests {
    func bones(_ messages: [OSC.Message]) -> [String: Quat] {
        var out: [String: Quat] = [:]
        for m in messages where m.address == "/VMC/Ext/Bone/Pos" {
            guard case .string(let name) = m.arguments[0] else { continue }
            let f = m.arguments.dropFirst().map { if case .float(let v) = $0 { Double(v) } else { Double.nan } }
            out[name] = Quat(ix: f[3], iy: f[4], iz: f[5], r: f[6])
        }
        return out
    }

    @Test func movingIsSharedBetweenRootAndSpine() throws {
        func root(_ share: Double, calibrated: Bool = true) throws -> (root: Vec3, lean: Double) {
            var settings = VMCSettings()
            settings.bodyMove = share
            let messages = VMC.messages(outputFrame(user: Vec3(0.1, 0.05, 0.2), calibrated: calibrated), settings: settings)
            let m = try #require(messages.first { $0.address == "/VMC/Ext/Root/Pos" })
            #expect(m.arguments[0] == .string("root"))
            let f = m.arguments.dropFirst().map { if case .float(let v) = $0 { Double(v) } else { Double.nan } }
            return (Vec3(f[0], f[1], f[2]), try #require(bones(messages)["Spine"]).angle(to: .identity))
        }
        // Unity: x = the avatar's right, z = front.
        let all = try root(1), none = try root(0), half = try root(0.5)
        expectClose(all.root, Vec3(-0.1, 0, 0.2), 1e-6)
        expectClose(all.lean, 0, 1e-3)
        expectClose(none.root, .zero)
        #expect(none.lean > 0.3 && half.lean < none.lean && half.lean > 0.1)
        expectClose(half.root, Vec3(-0.05, 0, 0.1), 1e-6)
        expectClose(try root(1, calibrated: false).root, .zero)
    }

    @Test func aFrameFitsInSmallBundlesAndEndsWithApply() {
        let messages = VMC.messages(outputFrame(), settings: VMCSettings())
        let bundles = OSC.bundles(messages)
        #expect(bundles.count > 1 && bundles.allSatisfy { $0.count <= 1400 })
        #expect(bundles.compactMap(OSC.decode).flatMap { $0 } == messages)
        #expect(messages.last?.address == "/VMC/Ext/Blend/Apply")
        #expect(messages.filter { $0.address == "/VMC/Ext/Blend/Val" }.count == 52)
    }

    @Test func okReportsCalibrationAndTracking() {
        func ok(_ f: OutputFrame) -> [OSC.Argument] { VMC.messages(f, settings: VMCSettings())[0].arguments }
        #expect(ok(outputFrame()) == [.int(1), .int(3), .int(0), .int(1)])
        #expect(ok(outputFrame(calibrated: false, faceFound: false)) == [.int(1), .int(0), .int(0), .int(0)])
    }

    @Test func namingFollowsTheSetting() {
        var settings = VMCSettings()
        let name = { VMC.messages(outputFrame(), settings: settings)
            .first { $0.address == "/VMC/Ext/Blend/Val" }!.arguments[0] }
        #expect(name() == .string("EyeBlinkLeft"))
        settings.naming = .camelCase
        #expect(name() == .string("eyeBlinkLeft"))
    }

    /// Unity is left-handed: applying a quaternion to a vector uses the same formula, so the
    /// avatar's axes can be checked directly. x = avatar's right, y = up, z = avatar's front.
    @Test func headTurnsTheWayTheUserDoes() throws {
        func nose(_ e: Euler) throws -> Vec3 {
            try #require(bones(VMC.messages(outputFrame(rotation: e), settings: VMCSettings()))["Head"]).act(Vec3(0, 0, 1))
        }
        #expect(try nose(Euler(yaw: 30)).x < -0.4)
        #expect(try nose(Euler(pitch: 30)).y > 0.4)
        let tilt = try #require(bones(VMC.messages(outputFrame(rotation: Euler(roll: 30)), settings: VMCSettings()))["Head"])
        #expect(tilt.act(Vec3(0, 1, 0)).x < -0.4)
    }

    @Test func theSpineLeansAndTheHeadKeepsItsDirection() throws {
        let e = Euler(yaw: 20, pitch: -5, roll: 4)
        // 10 cm to the user's left and 15 cm forward.
        var settings = VMCSettings()
        settings.bodyMove = 0
        let b = bones(VMC.messages(outputFrame(rotation: e, user: Vec3(0.1, 0, 0.15)), settings: settings))
        let spine = try #require(b["Spine"]), head = try #require(b["Head"])
        let top = spine.act(Vec3(0, 1, 0))
        #expect(top.x < -0.15 && top.z > 0.2)
        expectClose(spine * head, VMC.unity(e.quaternion), 1e-3)
    }

    @Test func noLeanWithoutACalibration() throws {
        let b = bones(VMC.messages(outputFrame(user: Vec3(0, 0, -0.5), calibrated: false), settings: VMCSettings()))
        expectClose(try #require(b["Spine"]), .identity, 1e-3)
    }

    @Test func eyeBonesAreOptIn() {
        var settings = VMCSettings()
        #expect(bones(VMC.messages(outputFrame(), settings: settings))["LeftEye"] == nil)
        settings.eyeBones = true
        #expect(bones(VMC.messages(outputFrame(), settings: settings))["LeftEye"] != nil)
    }
}
