import Foundation
import simd
import Testing

@testable import KizunaCore

struct MirrorTests {
    @Test func theAvatarBecomesTheUsersReflection() throws {
        let body = BodyTests(), rig = Rig()
        let pose = BodyTests.Pose(
            turn: 20, leftUpper: Vec3(0.3, -1, 0.4), leftLower: Vec3(-0.3, 0.6, 1),
            rightUpper: Vec3(-1, 0.3, 0.2), rightLower: Vec3(-0.2, 1, 0.1))
        let solved = body.settle(pose.joints(rig))
        let a = try body.avatar(solved), b = try body.avatar(solved.mirrored)
        let flip = Vec3(-1, 1, 1)
        for (one, other) in [("LeftUpper", "RightUpper"), ("LeftLower", "RightLower"), ("RightUpper", "LeftUpper"), ("chest", "chest")] {
            expectClose(try #require(b[one]), try #require(a[other]) * flip, 1e-6)
        }
    }

    @Test func headAndFaceAreReflected() {
        var frame = outputFrame(
            rotation: Euler(yaw: 20, pitch: 10, roll: 5), user: Vec3(0.1, 0.2, 0.3), position: Vec3(0.1, 0.2, 0.5),
            shapes: [.eyeBlinkLeft: 1, .jawOpen: 0.5])
        frame.leftEye = Euler(yaw: 7, pitch: 3).quaternion
        let m = frame.mirrored
        let e = Euler(m.pose.rotation)
        expectClose(e.yaw, -20); expectClose(e.pitch, 10); expectClose(e.roll, -5)
        #expect(m.pose.userPosition == Vec3(-0.1, 0.2, 0.3) && m.pose.position == Vec3(-0.1, 0.2, 0.5))
        expectClose(Euler(m.rightEye).yaw, -7); expectClose(Euler(m.rightEye).pitch, 3)
        #expect(m.blendShapes == BlendShapes([.eyeBlinkRight: 1, .jawOpen: 0.5]))
        #expect(m.mirrored.blendShapes == frame.blendShapes)
    }

    @Test(arguments: [5.0, 15, 24, 30, 45, 60]) func theRateIsKept(rate: Double) {
        var limiter = RateLimiter()
        // 60 fps with a little jitter.
        let taken = (0..<600).filter { limiter.take(Double($0) / 60 + ($0 % 2 == 0 ? 0.001 : -0.001), perSecond: rate) }
        expectClose(Double(taken.count) / 10, rate, 0.3)
    }
}
