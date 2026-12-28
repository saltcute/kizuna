import Foundation
import simd
import Testing

@testable import KizunaCore

/// Drives a calibrator with 60 fps frames from a phone 30° to one side.
struct Driver {
    var time: TimeInterval = 100
    let rig = Rig(yaw: 30, pitch: 10)
    var noise = SeededNoise()

    mutating func frame(_ user: Vec3 = .zero, _ turn: Quat = .identity, faceFound: Bool = true, jitter: Double = 0.0005)
        -> TrackingFrame
    {
        time += 1.0 / 60
        let wobble = Vec3(noise.next(), noise.next(), noise.next()) * jitter
        // `turn` is in the neutral head's axes, which is what the calibrator measures.
        return TrackingFrame(
            time: time, faceFound: faceFound, position: rig.position(user + wobble), rotation: rig.h0 * turn, up: rig.up)
    }
}

/// Repeatable, −0.5…0.5.
struct SeededNoise {
    private var state: UInt64 = 7
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53) - 0.5
    }
}

struct HeadCalibratorTests {
    var driver = Driver()

    func calibrator(_ change: (inout CalibrationSettings) -> Void = { _ in }) -> HeadCalibrator {
        var settings = CalibrationSettings()
        settings.startDelay = 1
        change(&settings)
        return HeadCalibrator(settings: settings, now: driver.time)
    }

    mutating func hold(_ c: inout HeadCalibrator, _ user: Vec3, _ seconds: Double, faceFound: Bool = true, jitter: Double = 0.0005)
        -> [HeadCalibrator.Event]
    {
        (0..<Int(seconds * 60)).flatMap { _ in c.push(driver.frame(user, faceFound: faceFound, jitter: jitter)) }
    }

    mutating func move(_ c: inout HeadCalibrator, from: Vec3, to: Vec3) -> [HeadCalibrator.Event] {
        (1...24).flatMap { c.push(driver.frame(from + (to - from) * Double($0) / 24)) }
    }

    mutating func leanAndSitBack(_ c: inout HeadCalibrator) -> [HeadCalibrator.Event] {
        hold(&c, .zero, 2) + move(&c, from: .zero, to: Vec3(0, 0, 0.1)) + hold(&c, Vec3(0, 0, 0.1), 0.8)
    }

    @Test mutating func measuresThePhone() throws {
        var c = calibrator()
        var events = leanAndSitBack(&c)
        #expect(c.step == .turn)
        for q in sweep(tiltedAxis, 30, steps: 180) {
            events += c.push(driver.frame(.zero, q))
            if events.contains(.captured(.turn)) { break }
        }
        #expect(events.dropLast() == [
            .step(.rest), .captured(.rest), .step(.lean), .captured(.lean), .step(.turn), .captured(.turn),
        ])
        guard case .finished(let result) = events.last else { Issue.record("not finished"); return }
        let capture = try result.get()
        expectClose(capture.phoneOffset.yaw, 30, 1)
        expectClose(capture.phoneOffset.pitch, 10, 1)
        expectClose(capture.leanDistance, 0.1, 0.002)
        expectClose(try #require(capture.calibration.turnAxis), tiltedAxis, 1e-4)
        expectClose(try #require(capture.calibration.up), driver.rig.up)
        expectClose(capture.calibration.h0, driver.rig.h0)
    }

    @Test mutating func ignoresTheUserStillSettlingAtTheStart() {
        // Leaning in to press the button is not the rest pose.
        var c = calibrator()
        #expect(hold(&c, Vec3(0, 0, 0.2), 0.9).isEmpty)
        #expect(c.step == .getReady)
    }

    @Test mutating func doesNotCaptureRestWhileMoving() {
        var c = calibrator()
        _ = hold(&c, .zero, 1.1)
        #expect(hold(&c, .zero, 3, jitter: 0.05).isEmpty)
        #expect(c.step == .rest)
    }

    @Test mutating func waitsForTheLean() {
        var c = calibrator()
        _ = hold(&c, .zero, 5)
        #expect(c.step == .lean)
    }

    @Test mutating func skipsTheTurnWhenOff() {
        var c = calibrator { $0.measureTurnAxis = false }
        guard case .finished(.success(let capture)) = leanAndSitBack(&c).first(where: {
            if case .finished = $0 { true } else { false }
        }) else { Issue.record("not finished"); return }
        #expect(capture.calibration.turnAxis == nil)
    }

    @Test mutating func aNodFails() {
        var c = calibrator()
        _ = leanAndSitBack(&c)
        let events = sweep(Vec3(1, 0, 0), 30).flatMap { c.push(driver.frame(.zero, $0)) }
        guard case .finished(.failure) = events.last else { Issue.record("should fail"); return }
    }

    @Test mutating func timesOut() {
        var c = calibrator { $0.stepTimeout = 3 }
        let events = hold(&c, .zero, 5)
        guard case .finished(.failure(let failure)) = events.first(where: {
            if case .finished = $0 { true } else { false }
        }) else { Issue.record("should time out"); return }
        #expect(failure.reason.contains("lean from your hips"))
    }

    @Test mutating func theTimerWaitsWhileTheFaceIsLost() {
        var c = calibrator { $0.stepTimeout = 3 }
        _ = hold(&c, .zero, 1.1, jitter: 0.05)
        #expect(hold(&c, .zero, 10, faceFound: false).isEmpty)
        #expect(c.step == .rest && c.progress.isPaused)
        // A stopped stream must not use up the step either.
        driver.time += 60
        #expect(hold(&c, .zero, 0.1).isEmpty)
    }
}

struct FaceCalibratorTests {
    static let neutral: [BlendShape: Double] = [
        .eyeBlinkLeft: 0.15, .eyeBlinkRight: 0.2, .eyeWideLeft: 0.05, .eyeWideRight: 0.04,
        .mouthSmileLeft: 0.18, .jawOpen: 0.03, .eyeLookOutLeft: 0.3,
    ]
    static let closed = neutral.merging([.eyeBlinkLeft: 0.78, .eyeBlinkRight: 0.72, .eyeWideLeft: 0]) { $1 }
    static let leftWide = neutral.merging([.eyeBlinkLeft: 0, .eyeBlinkRight: 0, .eyeWideLeft: 0.5]) { $1 }
    static let wide = leftWide.merging([.eyeWideRight: 0.42]) { $1 }

    var time: TimeInterval = 100
    var noise = SeededNoise()

    func calibrator(_ change: (inout CalibrationSettings) -> Void = { _ in }) -> FaceCalibrator {
        var settings = CalibrationSettings()
        settings.startDelay = 0
        change(&settings)
        return FaceCalibrator(settings: settings, now: time)
    }

    mutating func hold(_ c: inout FaceCalibrator, _ face: [BlendShape: Double], _ seconds: Double, faceFound: Bool = true)
        -> [FaceCalibrator.Event]
    {
        (0..<Int(seconds * 60)).flatMap { _ -> [FaceCalibrator.Event] in
            time += 1.0 / 60
            let shapes = BlendShapes(face.mapValues { $0 + noise.next() * 0.01 })
            return c.push(TrackingFrame(
                time: time, faceFound: faceFound, position: .zero, rotation: .identity, blendShapes: shapes))
        }
    }

    static func profile(_ events: [FaceCalibrator.Event]) -> FaceProfile? {
        for case .finished(.success(let p)) in events { return p }
        return nil
    }

    @Test mutating func mapsRestToZeroAndClosedToOne() throws {
        var c = calibrator()
        let events = hold(&c, Self.neutral, 1.2) + hold(&c, Self.closed, 1.2) + hold(&c, Self.wide, 1.2)
        let p = try #require(Self.profile(events))
        #expect(p.measured == .init(eyesClosed: true, eyesWide: true))
        let rest = p.apply(BlendShapes(Self.neutral))
        for shape in [BlendShape.eyeBlinkLeft, .eyeBlinkRight, .mouthSmileLeft, .eyeWideLeft] {
            #expect(rest[shape] < 0.02)
        }
        #expect(rest[.eyeLookOutLeft] == 0.3)
        let shut = p.apply(BlendShapes(Self.closed))
        #expect(shut[.eyeBlinkLeft] > 0.98 && shut[.eyeBlinkRight] > 0.98)
        #expect(p.apply(BlendShapes(Self.wide))[.eyeWideRight] > 0.98)
    }

    @Test mutating func waitsOutABlink() {
        var c = calibrator()
        var blinking = Self.neutral
        blinking[.eyeBlinkLeft] = 0.9
        blinking[.eyeBlinkRight] = 0.9
        _ = hold(&c, Self.neutral, 0.5) + hold(&c, blinking, 0.2) + hold(&c, Self.neutral, 0.5)
        #expect(c.step == .neutral)
        _ = hold(&c, Self.neutral, 0.8)
        #expect(c.step == .eyesClosed)
    }

    @Test mutating func closedEyesAreNotNeutralAndHalfClosedAreNotClosed() {
        var c = calibrator()
        _ = hold(&c, Self.closed, 2)
        #expect(c.step == .neutral)
        _ = hold(&c, Self.neutral, 1.2)
        var half = Self.neutral
        half[.eyeBlinkLeft] = 0.3
        half[.eyeBlinkRight] = 0.35
        _ = hold(&c, half, 3)
        #expect(c.step == .eyesClosed)
    }

    @Test mutating func keepsTheProfileWhenOnlyTheWideStepTimesOut() throws {
        var c = calibrator { $0.stepTimeout = 3 }
        let events = hold(&c, Self.neutral, 1.2) + hold(&c, Self.closed, 1.2) + hold(&c, Self.leftWide, 3.5)
        let p = try #require(Self.profile(events))
        #expect(!p.measured.eyesWide)
        #expect(p.ranges["eyeWideLeft"]?.max == 1)
    }

    @Test mutating func failsWhenTheEyesNeverClose() {
        var c = calibrator { $0.stepTimeout = 3 }
        let events = hold(&c, Self.neutral, 5)
        #expect(Self.profile(events) == nil)
        #expect(events.contains { if case .finished(.failure) = $0 { true } else { false } })
    }
}
