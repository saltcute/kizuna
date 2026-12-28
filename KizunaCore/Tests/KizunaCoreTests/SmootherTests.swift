import Foundation
import simd
import Testing

@testable import KizunaCore

struct SmootherTests {
    func frame(_ t: Double, yaw: Double = 0, x: Double = 0, found: Bool = true) -> OutputFrame {
        let q = Euler(yaw: yaw).quaternion
        return OutputFrame(
            time: t, faceFound: found,
            pose: CorrectedPose(userPosition: Vec3(x, 0, 0), position: Vec3(-x, 0, 0.6), rotation: q),
            isCalibrated: true, leftEye: q, rightEye: q, blendShapes: BlendShapes([.jawOpen: x]))
    }

    /// Yaw in degrees after each frame, at 60 fps.
    func run(_ strength: Double, _ input: [Double]) -> [Double] {
        var s = HeadSmoother()
        return input.enumerated().map { i, yaw in
            var f = frame(Double(i) / 60, yaw: yaw)
            s.apply(to: &f, strength: strength)
            return Euler(f.pose.rotation).yaw
        }
    }

    @Test func offIsAnExactPassthrough() {
        var s = HeadSmoother()
        for i in 0..<20 {
            let raw = frame(Double(i) / 60, yaw: Double(i * i % 7), x: Double(i % 3))
            var f = raw
            s.apply(to: &f, strength: 0)
            #expect(f.pose == raw.pose && f.leftEye == raw.leftEye && f.rightEye == raw.rightEye)
        }
    }

    @Test func noiseWhileStillIsMostlyGone() {
        var random = SystemRandomNumberGenerator()
        let noise = (0..<600).map { _ in Double.random(in: -0.2...0.2, using: &random) }
        func steps(_ v: [Double]) -> Double { zip(v, v.dropFirst()).reduce(0) { $0 + abs($1.1 - $1.0) } }
        #expect(steps(run(0.5, noise)) < 0.3 * steps(noise))
    }

    @Test func aTurnIsFollowedClosely() {
        // 60° per second, within 1.5 frames; and a slow 10° per second within 80 ms.
        #expect(abs(run(0.5, (0..<60).map(Double.init)).last! - 59) < 1.5)
        #expect(abs(run(0.5, (0..<120).map { Double($0) / 6 }).last! - 119.0 / 6) < 0.8)
    }

    @Test func positionsStayTogetherAndShapesAreLeftAlone() {
        var s = HeadSmoother()
        for i in 0..<30 {
            var f = frame(Double(i) / 60, x: i % 2 == 0 ? 0.01 : 0)
            let shapes = f.blendShapes
            s.apply(to: &f, strength: 1)
            expectClose(f.pose.position, Vec3(-f.pose.userPosition.x, 0, 0.6), 1e-9)
            #expect(f.blendShapes == shapes)
        }
    }

    @Test func aFoundFaceIsEasedInto() {
        var s = HeadSmoother(), last = 0.0, largest = 0.0
        for i in 0..<60 {
            // Lost from 10 to 20; then the head is somewhere else.
            var f = frame(Double(i) / 60, yaw: i < 20 ? 0 : 10, found: !(10..<20).contains(i))
            s.apply(to: &f, strength: 0.5)
            let yaw = Euler(f.pose.rotation).yaw
            if i < 20 { expectClose(yaw, 0) }
            largest = max(largest, abs(yaw - last))
            last = yaw
        }
        #expect(largest < 2)
        #expect(last > 9)
    }

    @Test func aNewClockStartsOver() {
        var s = HeadSmoother()
        var f = frame(100)
        s.apply(to: &f, strength: 1)
        f = frame(1, yaw: 30)
        s.apply(to: &f, strength: 1)
        expectClose(Euler(f.pose.rotation).yaw, 30)
    }
}
