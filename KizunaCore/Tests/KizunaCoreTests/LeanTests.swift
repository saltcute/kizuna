import CoreVideo
import Foundation
import simd
import Testing

@testable import KizunaCore

struct LeanTests {
    /// Sits still, then goes to `head`, the shoulders to `shoulders`; returns the leaning part.
    func settle(head: Vec3, shoulders: Vec3, share: Double = 0.3, measured: Bool = true) -> Vec3 {
        var e = LeanEstimator()
        let gap = Vec3(0.01, -0.25, -0.06)
        var out = Vec3.zero
        for i in 0..<240 {
            let t = Double(i) / 60, k = i < 60 ? 0.0 : min(1, Double(i - 60) / 30)
            if measured, i % 4 == 0 {
                let noise = Vec3(0, 0, 0.004 * sin(Double(i) * 5.1))
                e.push(head: head * k, shoulders: shoulders * k + gap + noise, at: t)
            }
            out = e.lean(head * k, share: share, at: t)
        }
        return out
    }

    @Test func aRollingChairIsNoLean() {
        #expect(simd_length(settle(head: Vec3(0.05, 0, 0.2), shoulders: Vec3(0.05, 0, 0.2))) < 0.025)
        #expect(simd_length(settle(head: Vec3(0, 0, -0.2), shoulders: Vec3(0, 0, -0.2))) < 0.025)
    }

    @Test func leaningIsNoMove() {
        let head = Vec3(-0.08, -0.03, 0.2)
        expectClose(settle(head: head, shoulders: head * 0.65), Vec3(-0.08, 0, 0.2), 0.025)
    }

    @Test func bothAtOnce() {
        // 10 cm of rolling and 10 cm of leaning.
        expectClose(settle(head: Vec3(0, 0, 0.2), shoulders: Vec3(0, 0, 0.165)), Vec3(0, 0, 0.1), 0.025)
    }

    @Test func theShareIsUsedWithoutAMeasurement() {
        expectClose(settle(head: Vec3(0, 0, 0.2), shoulders: .zero, measured: false), Vec3(0, 0, 0.06), 1e-3)
    }

    @Test func theDepthIsReadAtTheRightPlace() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_DepthFloat32, nil, &buffer)
        let map = try #require(buffer)
        CVPixelBufferLockBaseAddress(map, [])
        let base = CVPixelBufferGetBaseAddress(map)!, stride = CVPixelBufferGetBytesPerRow(map)
        for y in 0..<480 { for x in 0..<640 {
            (base + y * stride).assumingMemoryBound(to: Float32.self)[x] = x > 400 && y < 200 ? 0.7 : .nan
        } }
        CVPixelBufferUnlockBaseAddress(map, [])
        let depth = DepthPicture(map: map, focal: 0.74)
        expectClose(try #require(depth.distance(at: SIMD2(0.8, 0.2))), 0.7, 1e-6)
        #expect(depth.distance(at: SIMD2(0.2, 0.8)) == nil && depth.distance(at: SIMD2(5, 5)) == nil)
    }

    /// A real arm seen by the camera, with a guess that puts it too far forward.
    @Test func armsAreWhereTheDepthSaysTheyAre() throws {
        func sight(_ p: Vec3, _ distance: Double?) -> DepthArms.Sight { .init(ray: SIMD2(p.x, p.y) / -p.z, distance: distance) }
        let s = Vec3(0.17, -0.2, -0.75), e = s + Vec3(0.03, -0.308, 0.01), w = e + simd_normalize(Vec3(-0.4, 0.6, 0.5)) * 0.25
        let guess = (upper: Optional(Vec3(0.05, -0.22, 0.22)), fore: Optional(Vec3(-0.1, 0.12, 0.2)))
        var arm = DepthArms()
        let good = arm.bones(sight(s, 0.75), sight(e, -e.z), sight(w, -w.z), guess: guess, at: 1)
        expectClose(try #require(good.upper), e - s, 1e-6)
        expectClose(try #require(good.fore), w - e, 1e-6)
        // The hand covers the elbow, and the wrist's distance is the wall's.
        let covered = arm.bones(sight(s, 0.75), sight(e, 0.45), sight(w, 2.5), guess: guess, at: 1.1)
        #expect(degreesBetween(try #require(covered.upper), e - s) < 20)
        #expect(degreesBetween(try #require(covered.fore), w - e) < 20)
        let blind = arm.bones(sight(s, nil), sight(e, 0.7), nil, guess: guess, at: 1.2)
        #expect(blind.upper == nil)
        // Someone with short arms.
        for i in 0..<400 { _ = arm.bones(sight(s, 0.75), sight(s + (e - s) * 0.85, -(s + (e - s) * 0.85).z), nil, guess: guess, at: 2 + Double(i) / 60) }
        expectClose(arm.upperArm, 0.31 * 0.85, 0.005)
    }

    @Test func thePositionCalibrationAlsoMeasuresTheBody() async throws {
        var settings = Settings()
        settings.vmc.enabled = true
        settings.vmc.host = "127.0.0.1"
        settings.vmc.port = 29977
        settings.vmc.upperBody = true
        settings.calibration.startDelay = 0.2
        let engine = TrackingEngine(settings: settings)
        await engine.startSyntheticFace()
        for await _ in engine.snapshots { break }
        await engine.startHeadCalibration()
        for await event in engine.events {
            guard case .headFinished(let result) = event else { continue }
            let calibration = try result.get().calibration
            let body = try #require(calibration.body)
            expectClose(try #require(body.shoulderShare), 0.65, 0.03)
            expectClose(body.gap, Vec3(0, 0.25, 0), 0.02)
            expectClose(body.torsoTurn, 0, 1)
            // Kept in the file.
            let saved = try JSONDecoder().decode(PhoneCalibration.self, from: JSONEncoder().encode(calibration))
            #expect(saved.body == body)
            break
        }
        await engine.stop()
    }
}
