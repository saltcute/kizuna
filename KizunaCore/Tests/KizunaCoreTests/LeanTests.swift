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
}
