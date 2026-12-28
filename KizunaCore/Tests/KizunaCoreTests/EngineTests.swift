import Foundation
import simd
import Testing

@testable import KizunaCore

/// Real UDP on localhost. Each test uses its own port, because they run in parallel.
struct EngineTests {
    /// A stand-in for the receiving app, on its own queue.
    final class Receiver: Sendable {
        let packets: AsyncStream<Data>
        private let sink: AsyncStream<Data>.Continuation
        private let queue = DispatchQueue(label: "receiver")
        nonisolated(unsafe) private let socket: UDPSocket

        init() throws {
            let (packets, sink) = AsyncStream<Data>.makeStream()
            self.packets = packets
            self.sink = sink
            socket = try UDPSocket(port: 0, queue: queue) { data, _ in sink.yield(data) }
        }

        var port: UInt16 { socket.localPort }

        func request(from port: UInt16) {
            let json = #"{"messageType":"iOSTrackingDataRequest","time":5,"sentBy":"Test","ports":[\#(self.port)]}"#
            _ = socket.send(Data(json.utf8), to: Endpoint(ip: "127.0.0.1", port: port)!)
        }
    }

    static func settings(vtsPort: UInt16, vmcPort: UInt16? = nil) -> Settings {
        var s = Settings()
        s.vts.port = vtsPort
        if let vmcPort {
            s.vmc.enabled = true
            s.vmc.host = "127.0.0.1"
            s.vmc.port = vmcPort
        }
        s.calibration.startDelay = 0.2
        s.calibration.faceHold = 0.4
        return s
    }

    @Test(.timeLimit(.minutes(1))) func streamsToWhoeverAsks() async throws {
        let engine = TrackingEngine(settings: Self.settings(vtsPort: 29412))
        await engine.start()
        await engine.startSyntheticFace()
        let receiver = try Receiver()
        receiver.request(from: 29412)
        for await packet in receiver.packets.prefix(5) {
            let f = try JSONDecoder().decode(VTSTests.Received.self, from: packet)
            #expect(f.FaceFound && f.BlendShapes.count == 52)
        }
        await engine.stop()
    }

    @Test(.timeLimit(.minutes(1))) func streamsVMC() async throws {
        let receiver = try Receiver()
        let engine = TrackingEngine(settings: Self.settings(vtsPort: 29413, vmcPort: receiver.port))
        await engine.start()
        await engine.startSyntheticFace()
        var addresses: Set<String> = []
        for await packet in receiver.packets.prefix(6) {
            for message in try #require(OSC.decode(packet)) { addresses.insert(message.address) }
        }
        #expect(addresses == [
            "/VMC/Ext/OK", "/VMC/Ext/T", "/VMC/Ext/Root/Pos", "/VMC/Ext/Bone/Pos", "/VMC/Ext/Blend/Val", "/VMC/Ext/Blend/Apply",
        ])
        await engine.stop()
    }

    /// Without a calibration, landscape must look the same as portrait: upright.
    @Test(arguments: [0.0, 90, -90, 180]) func anUncalibratedHeadIsUprightInLandscape(roll: Double) async throws {
        let engine = TrackingEngine()
        // Straight ahead but turned on its side. The synthetic user keeps still when asked to.
        var user = SyntheticFace(phone: Euler(roll: roll))
        user.perform(.still)
        await engine.startSyntheticFace(user)
        for await s in engine.snapshots where s.time > 0 && s.framesPerSecond > 20 {
            expectClose(s.rotation.quaternion, .identity, 0.02)
            expectClose(s.rawRotation.quaternion, .identity, 0.02)
            break
        }
        await engine.stop()
    }

    /// Turning it on and off while running; receivers keep the last pose, so the arms go down first.
    @Test(.timeLimit(.minutes(1))) func theUpperBodyIsOptional() async throws {
        let receiver = try Receiver()
        var settings = Self.settings(vtsPort: 29416, vmcPort: receiver.port)
        let engine = TrackingEngine(settings: settings)
        await engine.start()
        await engine.startSyntheticFace()
        var frames = receiver.packets.compactMap { VMCTests().bones(OSC.decode($0) ?? []) }
            .filter { $0["Head"] != nil }.makeAsyncIterator()
        for _ in 0..<5 { #expect(await frames.next()?["LeftUpperArm"] == nil) }

        settings.vmc.upperBody = true
        await engine.apply(settings)
        for await s in engine.snapshots where s.body?.leftArm == true {
            #expect(s.body?.rightArm == true)
            break
        }
        while let bones = await frames.next(), bones["LeftUpperArm"] == nil {}

        settings.vmc.upperBody = false
        await engine.apply(settings)
        var last: Quat?
        while let bones = await frames.next(), let arm = bones["LeftUpperArm"] { last = arm }
        // Unity: a left arm points along −x in a T-pose. It hangs down at the end.
        #expect(try #require(last).act(Vec3(-1, 0, 0)).y < -0.9)
        for await s in engine.snapshots.prefix(1) { #expect(s.body == nil) }
        await engine.stop()
    }

    /// The synthetic user follows the prompts with the phone 30° to the side and 12° below.
    @Test(.timeLimit(.minutes(1))) func calibratesHeadThenFace() async throws {
        let engine = TrackingEngine(settings: Self.settings(vtsPort: 29414))
        await engine.start()
        await engine.startSyntheticFace()
        for await _ in engine.snapshots.prefix(1) {}
        await engine.startHeadCalibration()
        var events = engine.events.makeAsyncIterator()
        while let event = await events.next() {
            guard case .headFinished(let result) = event else { continue }
            let capture = try result.get()
            expectClose(capture.phoneOffset.yaw, 30, 1.5)
            expectClose(capture.phoneOffset.pitch, 12, 1.5)
            expectClose(try #require(capture.turnTiltDegrees), 13, 1.5)
            break
        }
        await engine.startFaceCalibration()
        while let event = await events.next() {
            guard case .faceFinished(let result) = event else { continue }
            let profile = try result.get()
            #expect(profile.measured == .init(eyesClosed: true, eyesWide: true))
            expectClose(try #require(profile.ranges["eyeBlinkLeft"]).max, 0.78, 0.03)
            break
        }
        await engine.stop()
    }

    @Test(.timeLimit(.minutes(1))) func thePortIsFreeAgainAfterEveryChange() async throws {
        let engine = TrackingEngine(settings: Self.settings(vtsPort: 29415))
        await engine.start()
        // Overlapping changes, as when a port is typed quickly.
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<20 {
                group.addTask {
                    var s = Self.settings(vtsPort: 29415)
                    s.vmc.host = "127.0.0.\(i + 1)"
                    await engine.apply(s)
                }
            }
        }
        await engine.startSyntheticFace()
        for await snapshot in engine.snapshots.prefix(2) { #expect(snapshot.vts?.error == nil) }
        await engine.stop()
    }

    @Test(.timeLimit(.minutes(1))) func aTakenPortIsReported() async throws {
        let blocker = try Receiver()
        let engine = TrackingEngine(settings: Self.settings(vtsPort: blocker.port))
        await engine.start()
        await engine.startSyntheticFace()
        for await snapshot in engine.snapshots.prefix(1) { #expect(snapshot.vts?.error?.contains("in use") == true) }
        await engine.stop()
    }

    @Test func holdsTheLastPoseWhenTheFaceIsLost() async {
        let engine = TrackingEngine()
        var frame = TrackingFrame(
            time: 1, faceFound: true, position: Vec3(0.1, 0, 0.5), rotation: Euler(yaw: 10).quaternion,
            blendShapes: BlendShapes([.jawOpen: 0.4]))
        engine.queue.sync { engine.ingest(frame) }
        frame = TrackingFrame(time: 2, faceFound: false, position: .zero, rotation: .identity)
        engine.queue.sync { engine.ingest(frame) }
        for await s in engine.snapshots.prefix(1) {
            #expect(!s.faceFound && s.rawPosition == Vec3(0.1, 0, 0.5) && s.shapes[.jawOpen] == 0.4)
        }
    }
}

struct DetectorTests {
    let calibration = PhoneCalibration(
        r: HeadFrame.straightOn, p0: Vec3(0, 0, 0.5), h0: .identity, up: Vec3(0, 1, 0))

    func frame(_ t: Double, x: Double = 0, tilt: Double = 0, found: Bool = true, blink: Double = 0) -> TrackingFrame {
        TrackingFrame(
            time: t, faceFound: found, position: Vec3(x, 0, 0.5), rotation: .identity,
            up: Euler(pitch: tilt).quaternion.act(Vec3(0, 1, 0)),
            blendShapes: BlendShapes([.eyeBlinkLeft: blink, .eyeBlinkRight: blink]))
    }

    @Test func aLastingTiltMeansThePhoneMoved() {
        var d = PhoneMovedDetector()
        d.push(frame(0, tilt: 8), calibration: calibration)
        d.push(frame(0.5, tilt: 0), calibration: calibration)
        d.push(frame(1.4, tilt: 8), calibration: calibration)
        #expect(!d.mayHaveMoved)
        d.push(frame(2.5, tilt: 8), calibration: calibration)
        #expect(d.mayHaveMoved)
        d.dismiss()
        d.push(frame(3, tilt: 8), calibration: calibration)
        #expect(!d.mayHaveMoved)
        // Putting it back re-arms the warning.
        d.push(frame(4, tilt: 0), calibration: calibration)
        d.push(frame(5, tilt: 8), calibration: calibration)
        d.push(frame(6.5, tilt: 8), calibration: calibration)
        #expect(d.mayHaveMoved)
    }

    @Test func aJumpAfterALongLossMeansThePhoneMoved() {
        func moved(lost: Double, x: Double) -> Bool {
            var d = PhoneMovedDetector()
            d.push(frame(0), calibration: calibration)
            d.push(frame(0.1, found: false), calibration: calibration)
            d.push(frame(0.1 + lost, x: x), calibration: calibration)
            return d.mayHaveMoved
        }
        #expect(moved(lost: 3, x: 0.2))
        #expect(!moved(lost: 3, x: 0.02))
        #expect(!moved(lost: 0.5, x: 0.2))
    }

    @Test func theGestureFiresOncePerHold() {
        var g = EyesClosedGesture()
        let fired = stride(from: 0.0, to: 6, by: 0.1).filter { t in
            g.push(frame(t, blink: t < 5 ? 0.9 : 0.1))
        }
        #expect(fired.count == 1)
        #expect(!stride(from: 6.0, to: 7.5, by: 0.1).contains { g.push(frame($0, blink: 0.9)) })
    }
}

struct StorageTests {
    let storage = Storage(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))

    @Test func roundTripsPlacements() throws {
        defer { try? FileManager.default.removeItem(at: storage.directory) }
        var list = PlacementList()
        try list.add("Desk left")
        let rig = Rig(yaw: 30)
        list.calibrateActive(.init(r: rig.r, p0: rig.rest, h0: rig.h0, up: rig.up), at: .now)
        try storage.save(list, as: "placements")
        let back = try #require(storage.load(PlacementList.self, from: "placements"))
        #expect(back.activeName == "Desk left" && back.active.calibration.isCalibrated)
        expectClose(Quat(back.active.calibration.r), Quat(rig.r))
    }

    @Test func settingsSurviveANewKey() throws {
        defer { try? FileManager.default.removeItem(at: storage.directory) }
        try storage.save(["vmc": ["host": "10.0.0.2"]], as: "settings")
        let settings = storage.load("settings", over: Settings())
        #expect(settings.vmc.host == "10.0.0.2")
        #expect(settings.vmc.port == 39539 && settings.vts.enabled)
    }

    @Test func anUnreadableFileIsSetAside() throws {
        defer { try? FileManager.default.removeItem(at: storage.directory) }
        try storage.save(["vmc": 3], as: "settings")
        #expect(storage.load("settings", over: Settings()) == Settings())
        #expect(FileManager.default.fileExists(
            atPath: storage.directory.appending(path: "settings.unreadable.json").path))
    }

    @Test func placementNamesStayUniqueAndOneIsAlwaysActive() throws {
        var list = PlacementList()
        #expect(throws: PlacementError.self) { try list.add(" Default ") }
        #expect(throws: PlacementError.self) { try list.add("  ") }
        try list.add("Left")
        try list.rename("Left", to: "Right")
        #expect(list.activeName == "Right")
        list.delete("Right")
        list.delete("Default")
        #expect(list.placements.count == 1 && list.active.name == "Default")
    }
}

struct LowLightTests {
    /// Whether it counts as dark after each ISO has lasted for its seconds.
    func dark(_ steps: [(iso: Double, seconds: Double)]) -> [Bool] {
        var d = LowLightDetector(), t = 0.0
        return steps.map { step in
            for _ in 0..<Int(step.seconds * 60) {
                d.push(CameraLight(iso: step.iso, exposure: 1.0 / 61), at: t)
                t += 1.0 / 60
            }
            return d.isDark
        }
    }

    @Test func onlyLastingDarknessCounts() {
        #expect(dark([(1600, 2), (640, 1), (1600, 2), (1600, 2)]) == [false, false, false, true])
        #expect(dark([(640, 10)]) == [false])
    }

    @Test func itDoesNotFlickerBetweenTheLimits() {
        #expect(dark([(900, 5), (1600, 4), (900, 5), (640, 2), (640, 2)]) == [false, true, true, true, false])
    }

    @Test func theSnapshotTellsTheCameraSettings() async {
        let engine = TrackingEngine(), light = CameraLight(iso: 1600, exposure: 1.0 / 61)
        engine.queue.sync {
            for i in 0...240 {
                engine.ingest(TrackingFrame(
                    time: Double(i) / 60, faceFound: i % 2 == 0, position: Vec3(0, 0, 0.5), rotation: .identity, light: light))
            }
        }
        for await s in engine.snapshots.prefix(1) { #expect(s.lowLight == light) }
    }
}
