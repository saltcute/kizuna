import Foundation
import simd
import Testing

@testable import KizunaCore

struct MathTests {
    @Test func eulerSignsFollowTheConvention() {
        // +yaw turns the nose (−z) toward the user's left (−x), +pitch lifts it,
        // +roll tilts the top of the head left.
        expectClose(Euler(yaw: 90).quaternion.act(Vec3(0, 0, -1)), Vec3(-1, 0, 0))
        expectClose(Euler(pitch: 90).quaternion.act(Vec3(0, 0, -1)), Vec3(0, 1, 0))
        expectClose(Euler(roll: 90).quaternion.act(Vec3(0, 1, 0)), Vec3(-1, 0, 0))
    }

    static let samples: [(Vec3, Euler)] = [
        (Vec3(0, 0, 0.08), Euler()),
        (Vec3(0.03, -0.02, 0.05), Euler(yaw: 20, pitch: -10, roll: 5)),
        (Vec3(-0.04, 0.01, -0.02), Euler(yaw: -35, pitch: 15, roll: -12)),
    ]

    /// A calibrated phone is turned in its place: the same movement still gives the same result.
    @Test(arguments: [90.0, -90, 180]) func turningThePhoneKeepsTheCalibration(roll: Double) throws {
        let before = Rig(yaw: 30, pitch: 12), after = Rig(yaw: 30, pitch: 12, roll: roll)
        let calibration = PhoneCalibration(r: before.r, p0: before.rest, h0: before.h0, up: before.up)
        let edge = ScreenEdge.top.next(up: after.up, reference: before.up)
        #expect(edge != .top)
        let turned = calibration.turned(edge)
        expectClose(try #require(turned.up), after.up, 1e-9)
        #expect(turned.r.isRotation())
        // `Rig` keeps the camera's own offset fixed to the phone, so compare from the turned rest point.
        let user = Vec3(0.05, 0.02, 0.1), turn = Euler(yaw: 20, pitch: -5).quaternion
        let pose = Corrector(turned).correct(
            position: after.r.transpose * user + turned.p0, rotation: after.rotation(turn))
        expectClose(pose.userPosition, user, 1e-9)
        expectClose(pose.rotation, Corrector(calibration).correct(position: before.position(user), rotation: before.rotation(turn)).rotation, 1e-6)
    }

    /// Includes rolled phones (landscape on a stand), which gravity makes possible from one lean.
    @Test(arguments: [
        Euler(yaw: 30), Euler(yaw: -45), Euler(pitch: 15), Euler(yaw: 30, pitch: 15),
        Euler(yaw: 30, pitch: 15, roll: 10), Euler(yaw: -60, pitch: -20, roll: -25),
        Euler(yaw: 20, pitch: 5, roll: 90), Euler(yaw: 20, pitch: 5, roll: -90),
    ])
    func recoversUserMotion(offset: Euler) throws {
        let rig = Rig(yaw: offset.yaw, pitch: offset.pitch, roll: offset.roll)
        let r = try HeadFrame.build(
            rest: rig.position(.zero), lean: rig.position(Vec3(0, 0, 0.1)), up: rig.up, minLean: 0.05
        ).get()
        #expect(r.isRotation())
        expectClose(Quat(r), Quat(rig.r))
        let corrector = Corrector(.init(r: r, p0: rig.position(.zero), h0: rig.h0))
        for (position, euler) in Self.samples {
            // The user-frame rotation, conjugated into the straight-on phone's axes.
            let user = HeadFrame.straightOnQ * euler.quaternion * HeadFrame.straightOnQ.conjugate
            let out = corrector.correct(position: rig.position(position), rotation: rig.rotation(user))
            expectClose(out.userPosition, position)
            expectClose(out.rotation, euler.quaternion)
        }
    }

    @Test func aLeanThatDropsKeepsLeftLevel() throws {
        // Leaning lowers the head. The reference's "phone edge is level" rule tilts left here.
        let rig = Rig(yaw: 35)
        let r = try HeadFrame.build(
            rest: rig.position(.zero), lean: rig.position(Vec3(0, -0.05, 0.1)), up: rig.up, minLean: 0.05
        ).get()
        expectClose(r.transpose * Vec3(1, 0, 0), rig.r.transpose * Vec3(1, 0, 0))
    }

    @Test func identityIsAnExactPassthrough() {
        // The lean pitch setting must not touch it either.
        let corrector = Corrector(.identity, leanPitchPer10cm: -2)
        let q = Euler(yaw: 15, pitch: -5, roll: 8).quaternion
        let out = corrector.correct(position: Vec3(0.03, -0.1, 0.6), rotation: q)
        #expect(out.position == Vec3(0.03, -0.1, 0.6))
        expectClose(out.rotation, q)
    }

    @Test func badLeansAreRejected() {
        let rig = Rig(yaw: 30, pitch: 10)
        func build(_ lean: Vec3) -> Result<Mat3, FrameBuildError> {
            HeadFrame.build(rest: rig.position(.zero), lean: rig.position(lean), up: rig.up, minLean: 0.05)
        }
        #expect(throws: FrameBuildError.self) { try build(Vec3(0, 0, 0.02)).get() }
        #expect(throws: FrameBuildError.self) { try build(Vec3(0, 0, -0.1)).get() }
        #expect(throws: FrameBuildError.self) { try build(Vec3(0, -0.1, 0.01)).get() }
    }

    @Test func turnAxisWaitsForBothSidesAndTheReturn() throws {
        var axis = TurnAxis(minTurnDegrees: 20)
        let deltas = sweep(tiltedAxis, 30)
        for d in deltas.prefix(61) { axis.push(d) }
        #expect(!axis.isDone)
        for d in deltas.dropFirst(61) { axis.push(d) }
        #expect(axis.isDone)
        expectClose(try axis.result().get().axis, tiltedAxis)
    }

    @Test func aNodIsNotATurn() {
        var axis = TurnAxis(minTurnDegrees: 20)
        for d in sweep(Vec3(1, 0, 0), 30) { axis.push(d) }
        #expect(axis.isDone)
        #expect(throws: FrameBuildError.self) { try axis.result().get() }
    }

    @Test func saysWhereThePhoneStands() {
        // A phone turned counter-clockwise as seen from above stands to the user's left; one whose
        // camera tilts up stands below eye level.
        let rig = Rig(yaw: 30, pitch: 12)
        let c = PhoneCalibration(r: rig.r, p0: Vec3(0, 0, 0.5), h0: rig.h0, up: rig.up)
        expectClose(c.phoneDirection.left, 30)
        expectClose(c.phoneDirection.above, -12)
    }

    @Test func calibrationJSONRoundTrips() throws {
        let rig = Rig(yaw: 30, pitch: 15, roll: 5)
        let c = PhoneCalibration(r: rig.r, p0: rig.rest, h0: rig.h0, turnAxis: tiltedAxis, up: rig.up)
        let back = try JSONDecoder().decode(PhoneCalibration.self, from: JSONEncoder().encode(c))
        expectClose(Quat(back.r), Quat(c.r))
        expectClose(back.h0, c.h0)
        #expect(back.p0 == c.p0 && back.turnAxis == c.turnAxis && back.up == c.up)
    }
}

/// ARKit's documented axes, checked with poses built by hand.
struct ARKitPoseTests {
    private func matrix(_ rotation: simd_quatf, _ t: SIMD3<Float>) -> simd_float4x4 {
        var m = simd_float4x4(rotation)
        m.columns.3 = SIMD4(t, 1)
        return m
    }
    private let none = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    private let view = matrix_identity_float4x4

    @Test func aFaceLookingAtThePhoneIsNeutral() {
        // 50 cm in front of the camera (−z), toward the user's own left: the camera's right (+x).
        let head = ARKitPose.head(view: view, face: matrix(none, [0.1, 0.05, -0.5]))
        expectClose(head.position, Vec3(-0.1, 0.05, 0.5))
        expectClose(head.rotation, .identity)
    }

    @Test func rotationSigns() {
        func euler(_ axis: SIMD3<Float>) -> Euler {
            let q = simd_quatf(angle: 20 * .pi / 180, axis: axis)
            return Euler(ARKitPose.head(view: view, face: matrix(q, [0, 0, -0.5])).rotation)
        }
        // Face space: x = own left, y = up, z = nose. About +y the nose goes to the own left.
        expectClose(euler([0, 1, 0]).yaw, 20, 1e-4)
        // About +x (own left) the nose goes down.
        expectClose(euler([1, 0, 0]).pitch, -20, 1e-4)
        // About +z (nose) the top of the head goes to the own right.
        expectClose(euler([0, 0, 1]).roll, -20, 1e-4)
    }

    @Test func upFollowsTheViewMatrix() {
        let face = matrix(none, [0, 0, -0.5])
        expectClose(ARKitPose.head(view: view, face: face).up, Vec3(0, 1, 0))
        // Phone leaning back 30°, screen tilted up: up is partly out of the screen.
        let camera = matrix(simd_quatf(angle: 30 * .pi / 180, axis: [1, 0, 0]), .zero)
        let up = ARKitPose.head(view: camera.inverse, face: camera * face).up
        expectClose(up, Vec3(0, cos(.pi / 6), 0.5), 1e-5)
    }

    @Test func eitherCameraZGivesTheSamePose() {
        // The same scene, with a camera whose z points out of the screen instead.
        let camera = matrix(simd_quatf(angle: 0.3, axis: simd_normalize([1, 2, 0.5])), [0.2, 1, 3])
        let face = camera * matrix(simd_quatf(angle: 0.5, axis: simd_normalize([0.3, 1, 0.2])), [0.1, 0.05, -0.5])
        let turned = camera * matrix(simd_quatf(angle: .pi, axis: [0, 1, 0]), .zero)
        let a = ARKitPose.head(view: camera.inverse, face: face)
        let b = ARKitPose.head(view: turned.inverse, face: face)
        expectClose(a.position, b.position, 1e-5)
        expectClose(a.rotation, b.rotation, 1e-3)
        expectClose(a.up, b.up, 1e-5)
        #expect(a.position.z > 0)
    }
}
