import Foundation
import simd
import Testing

@testable import KizunaCore

struct HandTests {
    static let fist = HandBend(thumb: Vec3(0.5, 0.8, 0.3), fingers: .init(repeating: Vec3(1.3, 1.6, 0), count: 4))
    static let pointing = HandBend(thumb: Vec3(0.4, 0.7, 0.2), fingers: [Vec3(0.05, 0.1, 0)] + .init(repeating: Vec3(1.2, 1.6, 0), count: 3))
    static let open = HandBend(thumb: Vec3(-0.1, 0, 0), fingers: [Vec3(0, 0.05, 0.15), Vec3(0, 0.05, 0), Vec3(0, 0.05, -0.1), Vec3(0, 0.05, -0.25)])

    /// A raised left hand in the picture's axes: fingers up, palm to the camera, turned by the angles.
    static func raised(_ turn: Double, _ tilt: Double) -> Quat {
        // T-pose → fingers up (+y), palm (−y) toward the camera (+z).
        let up = Quat(Mat3(Vec3(0, 1, 0), Vec3(0, 0, -1), Vec3(-1, 0, 0)))
        return Quat(angle: turn * degreesToRadians, axis: Vec3(0, 1, 0)) * Quat(angle: tilt * degreesToRadians, axis: Vec3(1, 0, 0)) * up
    }

    static func picture(_ bend: HandBend, _ q: Quat, isLeft: Bool, noise: Double = 0) -> [HandFitter.Point] {
        HandModel.points(bend).enumerated().map { i, m in
            let p = q.act(m) * 0.12, n = noise * 0.12
            return .init(
                position: SIMD2((p.x + n * sin(Double(i) * 12.9)) * (isLeft ? 1 : -1) + 0.4, p.y + n * cos(Double(i) * 7.7) + 0.5),
                confidence: 0.8)
        }
    }

    /// How far each finger is bent in all, degrees.
    static func curl(_ fingers: [Quat]) -> [Double] {
        (0..<5).map { f in (0..<3).reduce(0) { $0 + fingers[f * 3 + $1].angle(to: .identity) * radiansToDegrees } }
    }

    @Test(arguments: [true, false], [0.0, 30, -35])
    func thePoseIsFoundInAFlatPicture(isLeft: Bool, turn: Double) throws {
        for (name, bend) in [("open", Self.open), ("fist", Self.fist), ("pointing", Self.pointing)] {
            let q = Self.raised(turn, 15)
            var fitter = HandFitter()
            let arm = q.act(Vec3(1, 0, 0)) * Vec3(isLeft ? 1 : -1, 1, 1)
            let found = fitter.fit(Self.picture(bend, q, isLeft: isLeft, noise: 0.02), isLeft: isLeft, forearm: arm)
            let fit = try #require(found, "\(name)")
            #expect(fit.pose.rotation.isRotation())
            let expected = isLeft ? Mat3(q) : HandPose(rotation: Mat3(q), fingers: []).mirrored(Mat3(diagonal: Vec3(-1, 1, 1))).rotation
            let off = Quat(fit.pose.rotation).angle(to: Quat(expected)) * radiansToDegrees
            #expect(off < 20, "\(name): hand off by \(off)")
            for (f, (a, b)) in zip(Self.curl(fit.pose.fingers), Self.curl(bend.leftFingers)).enumerated() where f > 0 {
                #expect(abs(a - b) < 40, "\(name) finger \(f): \(a) vs \(b)")
            }
        }
    }

    @Test func aHandHalfOutOfThePictureIsLeftAlone() {
        var points = Self.picture(Self.open, Self.raised(0, 0), isLeft: true)
        for i in 9..<21 { points[i].confidence = 0 }
        var fitter = HandFitter()
        #expect(fitter.fit(points, isLeft: true, forearm: nil) == nil)
    }

    /// The avatar's hands must point, face and bend like the user's.
    @Test(arguments: [(0.0, 0.0, 0.0), (35.0, 12.0, 0.0), (-40.0, -20.0, 90.0)])
    func theAvatarsHandsFollowTheUsers(phone: (Double, Double, Double)) throws {
        let rig = Rig(yaw: phone.0, pitch: phone.1, roll: phone.2)
        let pose = BodyTests.Pose(
            leftUpper: Vec3(0.3, -1, 0.2), leftLower: Vec3(0.1, 1, 0.4), rightUpper: Vec3(-0.4, -1, 0), rightLower: Vec3(0, 0.2, 1))
        // Left: fingers up, palm forward. Right: fingers forward, palm down. Columns: along ±x, back, thumb.
        let l = simd_normalize(Vec3(0, 1, 0.2)), lBack = simd_normalize(Vec3(0, 0.2, -1))
        let r = simd_normalize(Vec3(0.2, 0, 1)), rBack = Vec3(0, 1, 0)
        let left = Mat3(l, lBack, simd_cross(l, lBack)), right = Mat3(-r, rBack, simd_cross(-r, rBack))
        #expect(left.isRotation() && right.isRotation())
        var joints = pose.joints(rig)
        joints.leftHand = HandPose(rotation: rig.r.transpose * left, fingers: Self.pointing.leftFingers)
        joints.rightHand = HandPose(rotation: rig.r.transpose * right, fingers: Self.fist.leftFingers.map(\.mirrored))
        var solver = UpperBodySolver()
        var body = solver.pose(at: 0, hands: true)
        for i in 0..<120 {
            solver.push(joints, r: rig.r, at: Double(i) / 60)
            body = solver.pose(at: Double(i) / 60, hands: true)
        }
        let b = VMCTests().bones(VMC.messages(outputFrame(body: body), settings: VMCSettings()))
        #expect(b.count == 6 + 32)
        for (side, x, along, back) in [("Left", -1.0, l, lBack), ("Right", 1.0, r, rBack)] {
            let hand = b["Spine"]! * b[side + "UpperArm"]! * b[side + "LowerArm"]! * (try #require(b[side + "Hand"]))
            expectClose(hand.act(Vec3(x, 0, 0)), BodyTests().unity(along), 0.03)
            expectClose(hand.act(Vec3(0, 1, 0)), BodyTests().unity(back), 0.03)
            // The twist doesn't move the forearm itself.
            let lower = (b["Spine"]! * b[side + "UpperArm"]! * b[side + "LowerArm"]!).act(Vec3(x, 0, 0))
            expectClose(lower, BodyTests().unity(side == "Left" ? pose.leftLower : pose.rightLower), 0.02)
            // The little finger curls toward the palm.
            let tip = hand * b[side + "LittleProximal"]! * b[side + "LittleIntermediate"]!
            #expect(simd_dot(tip.act(Vec3(x, 0, 0)), hand.act(Vec3(x, 0, 0))) < -0.5)
            let first = hand * b[side + "LittleProximal"]!
            #expect(simd_dot(first.act(Vec3(x, 0, 0)), hand.act(Vec3(0, -1, 0))) > 0.9)
        }
        #expect(try #require(b["LeftIndexProximal"]).angle(to: .identity) < 0.1)
    }

    @Test func mirroringAHandTwiceGivesItBack() {
        let hand = HandPose(rotation: Mat3(Self.raised(20, 10)), fingers: Self.pointing.leftFingers)
        let s = Mat3(diagonal: Vec3(-1, 1, 1))
        #expect(hand.mirrored(s).mirrored(s) == hand && hand.mirrored(s).rotation.isRotation())
    }
}
