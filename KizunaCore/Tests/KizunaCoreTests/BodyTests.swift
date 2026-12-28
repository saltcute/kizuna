import CoreVideo
import Foundation
import simd
import Testing

@testable import KizunaCore

struct BodyTests {
    /// Directions in the user frame: left, up, forward.
    struct Pose {
        var turn = 0.0
        var leftUpper = Vec3(1, 0, 0), leftLower = Vec3(1, 0, 0)
        var rightUpper = Vec3(-1, 0, 0), rightLower = Vec3(-1, 0, 0)

        func joints(_ rig: Rig = Rig()) -> BodyJoints {
            let across = Euler(yaw: turn).quaternion.act(Vec3(0.18, 0, 0))
            let l = across, r = -across
            let le = l + simd_normalize(leftUpper) * 0.3, re = r + simd_normalize(rightUpper) * 0.3
            return BodyJoints(
                leftShoulder: rig.position(l), leftElbow: rig.position(le),
                leftWrist: rig.position(le + simd_normalize(leftLower) * 0.25),
                rightShoulder: rig.position(r), rightElbow: rig.position(re),
                rightWrist: rig.position(re + simd_normalize(rightLower) * 0.25))
        }
    }

    /// The pose after holding still for a while.
    func settle(_ joints: BodyJoints, r: Mat3 = HeadFrame.straightOn) -> UpperBody {
        var solver = UpperBodySolver()
        for i in 0..<120 {
            solver.push(joints, r: r, at: Double(i) / 60)
            _ = solver.pose(at: Double(i) / 60)
        }
        return solver.pose(at: 2)
    }

    /// What a receiver's avatar does with the bones. Unity: x = avatar's right, y = up, z = front.
    func avatar(_ body: UpperBody, user: Vec3 = .zero) throws -> [String: Vec3] {
        let b = VMCTests().bones(VMC.messages(outputFrame(user: user, body: body), settings: VMCSettings()))
        let spine = try #require(b["Spine"])
        var out = ["chest": spine.act(Vec3(0, 0, 1)), "head": (spine * b["Head"]!).act(Vec3(0, 0, 1))]
        for (side, x) in [("Left", -1.0), ("Right", 1.0)] {
            let upper = spine * (try #require(b[side + "UpperArm"]))
            out[side + "Upper"] = upper.act(Vec3(x, 0, 0))
            out[side + "Lower"] = (upper * (try #require(b[side + "LowerArm"]))).act(Vec3(x, 0, 0))
        }
        return out
    }

    func unity(_ user: Vec3) -> Vec3 { simd_normalize(user * Vec3(-1, 1, 1)) }

    @Test func aTPoseIsTheReceiversRestPose() {
        let body = settle(Pose().joints())
        for q in [body.left.upper, body.left.elbow, body.right.upper, body.right.elbow] { expectClose(q, .identity, 1e-2) }
        expectClose(body.torsoTurn, 0, 0.1)
    }

    /// Left and right differ on purpose, so swapped arms or a wrong sign can't pass.
    @Test(arguments: [(0.0, 0.0, 0.0), (35.0, 12.0, 0.0), (-40.0, -20.0, 10.0)])
    func theAvatarsArmsPointWhereTheUsersDo(phone: (Double, Double, Double)) throws {
        let rig = Rig(yaw: phone.0, pitch: phone.1, roll: phone.2)
        let pose = Pose(
            turn: 20, leftUpper: Vec3(0.3, -1, 0.4), leftLower: Vec3(-0.3, 0.6, 1),
            rightUpper: Vec3(-1, 0.3, 0.2), rightLower: Vec3(-0.2, 1, 0.1))
        // Leaning as well: the arms are measured in the room, so the lean must not move them.
        let a = try avatar(settle(pose.joints(rig), r: rig.r), user: Vec3(0.08, 0, 0.12))
        expectClose(try #require(a["LeftUpper"]), unity(pose.leftUpper), 0.02)
        expectClose(try #require(a["LeftLower"]), unity(pose.leftLower), 0.02)
        expectClose(try #require(a["RightUpper"]), unity(pose.rightUpper), 0.02)
        expectClose(try #require(a["RightLower"]), unity(pose.rightLower), 0.02)
        // Turned toward the user's left, and the head keeps facing forward.
        #expect(try #require(a["chest"]).x < -0.25)
        expectClose(try #require(a["head"]), Vec3(0, 0, 1), 1e-3)
    }

    @Test func theElbowOnlyBendsLikeAHinge() {
        let body = settle(Pose(leftUpper: Vec3(0.2, -1, 0.1), leftLower: Vec3(-0.4, 0.2, 1)).joints())
        let axis = simd_normalize(body.left.elbow.imag)
        #expect(abs(axis.y) > 0.999)
    }

    @Test func aStraightArmHasNoSuddenTwist() {
        // The forearm wobbles 2° around straight, as a detector does.
        let twist = { (y: Double, z: Double) in
            settle(Pose(leftUpper: Vec3(1, 0, 0), leftLower: Vec3(1, y, z)).joints()).left.upper
        }
        for (y, z) in [(0.035, 0.0), (-0.035, 0.0), (0.0, -0.035)] { expectClose(twist(y, z), .identity, 0.02) }
    }

    @Test func whatIsOutOfViewComesToRest() throws {
        var solver = UpperBodySolver()
        let pose = Pose(leftUpper: Vec3(1, 0.5, 0), leftLower: Vec3(0, 1, 0), rightUpper: Vec3(-1, 0.5, 0), rightLower: Vec3(0, 1, 0))
        var t = 0.0
        func run(_ joints: BodyJoints, _ seconds: Double) -> UpperBody {
            for _ in 0..<Int(seconds * 60) {
                t += 1.0 / 60
                solver.push(joints, r: HeadFrame.straightOn, at: t)
                _ = solver.pose(at: t)
            }
            return solver.pose(at: t)
        }
        _ = run(pose.joints(), 2)
        // The left hand and the whole right arm disappear.
        var joints = pose.joints()
        joints.leftWrist = nil
        joints.rightElbow = nil
        joints.rightWrist = nil
        let soon = run(joints, 0.3)
        #expect(soon.right.isTracked)
        expectClose(try #require(try avatar(soon)["RightUpper"]), unity(pose.rightUpper), 0.02)
        let later = run(joints, 4)
        #expect(later.left.isTracked && !later.right.isTracked)
        let a = try avatar(later)
        expectClose(try #require(a["LeftUpper"]), unity(pose.leftUpper), 0.02)
        #expect(try #require(a["RightUpper"]).y < -0.9)
        // Both forearms are nearly in line with their upper arms again.
        #expect(simd_dot(try #require(a["LeftUpper"]), try #require(a["LeftLower"])) > 0.9)
    }

    @Test func aMirroredPictureCanBePutRight() {
        let pose = Pose(turn: 15, leftUpper: Vec3(0.2, -1, 0), leftLower: Vec3(0, 0, 1), rightUpper: Vec3(-1, 1, 0), rightLower: Vec3(0, 1, 0.5))
        let joints = pose.joints()
        #expect(joints.mirrored(.top) != joints && joints.mirrored(.top).mirrored(.top) == joints)
        // The left hand is up in the mirrored picture.
        #expect(joints.mirrored(.top).leftWrist!.y > joints.mirrored(.top).leftShoulder!.y)
        // In landscape up is along x, and has to stay up.
        let landscape = pose.joints(Rig(roll: 90))
        let edge = ScreenEdge.top.next(up: Rig(roll: 90).up)
        #expect(edge == .right || edge == .left)
        let up = Rig(roll: 90).up, m = landscape.mirrored(edge)
        #expect(simd_dot(m.leftWrist! - m.leftShoulder!, up) > 0.2)
    }

    /// From flat points alone, arms in front of the body come out right.
    @Test(arguments: [0.0, 90]) func aFlatPictureIsEnoughForTheArms(roll: Double) throws {
        let pose = Pose(
            leftUpper: Vec3(0.4, -1, 0.3), leftLower: Vec3(-0.3, 0.6, 0.7), rightUpper: Vec3(-1, 0.3, 0.4), rightLower: Vec3(-0.2, 1, 0.3))
        let edge = ScreenEdge.top.next(up: Rig(roll: roll).up)
        let full = pose.joints(Rig(roll: roll))
        let flat = { (v: Vec3?) in v.map { v in let p = edge.fromPicture.transpose * v; return SIMD2(p.x, p.y) * 0.7 } }
        var arms = FlatArms()
        var joints = arms.joints(FlatArms.Points(
            leftShoulder: flat(full.leftShoulder), leftElbow: flat(full.leftElbow), leftWrist: flat(full.leftWrist),
            rightShoulder: flat(full.rightShoulder), rightElbow: flat(full.rightElbow), rightWrist: flat(full.rightWrist)))
        for key in [\BodyJoints.leftShoulder, \.leftElbow, \.leftWrist, \.rightShoulder, \.rightElbow, \.rightWrist] {
            joints[keyPath: key] = joints[keyPath: key].map(edge.canonical)
        }
        let body = settle(joints, r: Rig(roll: roll).r)
        expectClose(body.torsoTurn, 0)
        let a = try avatar(body)
        for (name, d) in [("LeftUpper", pose.leftUpper), ("LeftLower", pose.leftLower), ("RightUpper", pose.rightUpper), ("RightLower", pose.rightLower)] {
            #expect(degreesBetween(try #require(a[name]), unity(d)) < 25, "\(name)")
        }
    }

    @Test func onlyPhonesWithout3DAreWarned() {
        func limited(_ learned: Body3DSupport?, _ model: String) -> Bool {
            Body3DSupport.isLimited(learned, model: model, system: "18.7")
        }
        #expect(limited(nil, "iPhone11,8") && !limited(nil, "iPhone18,3") && !limited(nil, "iPhone12,1"))
        // What was seen counts more than the model, until iOS is updated.
        #expect(!limited(.init(works: true, system: "18.7"), "iPhone11,8") && limited(.init(works: false, system: "18.7"), "iPhone12,1"))
        #expect(limited(.init(works: true, system: "18.6"), "iPhone11,8") && !limited(.init(works: false, system: "18.6"), "iPhone12,1"))
    }

    @Test func bonesAreOnlySentWithABody() {
        let without = VMCTests().bones(VMC.messages(outputFrame(), settings: VMCSettings()))
        #expect(without.keys.sorted() == ["Head", "Spine"])
        let with = VMCTests().bones(VMC.messages(outputFrame(body: settle(Pose().joints())), settings: VMCSettings()))
        #expect(with.keys.sorted() == ["Head", "LeftLowerArm", "LeftUpperArm", "RightLowerArm", "RightUpperArm", "Spine"])
    }

    @Test func theScreenEdgeDoesNotFlicker() {
        #expect(ScreenEdge.top.next(up: Vec3(0.75, 0.66, 0)) == .top)
        #expect(ScreenEdge.right.next(up: Vec3(0.66, 0.75, 0)) == .right)
        #expect(ScreenEdge.right.next(up: Vec3(0.1, 0.05, 1)) == .right)
        #expect(ScreenEdge.top.next(up: Vec3(0.9, 0.4, 0)) == .right)
        #expect(ScreenEdge.top.next(up: Vec3(0, -1, 0)) == .bottom)
    }

    /// Vision's 3D request fails for good when the picture changes shape.
    @Test func theDetectorSurvivesTurningThePhone() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &buffer)
        let picture = try #require(buffer)
        let detector = BodyDetector()
        for edge in [ScreenEdge.top, .top, .right, .right, .bottom, .left, .top] {
            #expect(try detector.joints(in: picture, upEdge: edge) == BodyJoints())
        }
    }

    @Test func theScreenEdgeFollowsGravity() {
        #expect(ScreenEdge.top.next(up: Vec3(0.1, 0.9, 0.3)) == .top)
        #expect(ScreenEdge.top.next(up: Vec3(0.9, 0.2, 0.3)) == .right)
        #expect(ScreenEdge.top.next(up: Vec3(-0.9, 0.2, 0.3)) == .left)
        #expect(ScreenEdge.top.next(up: Vec3(0, -1, 0)) == .bottom)
        for edge in ScreenEdge.allCases {
            // Up in the upright picture is that edge; the user is on the far side of the camera's axis.
            #expect(ScreenEdge.top.next(up: edge.canonical(Vec3(0, 1, 0))) == edge)
            #expect(edge.canonical(Vec3(0, 0, -1)) == Vec3(0, 0, 1))
        }
        // The user's left is on the right of a picture that isn't mirrored, and on the left of the screen.
        #expect(ScreenEdge.top.canonical(Vec3(1, 0, 0)) == Vec3(-1, 0, 0))
    }
}
