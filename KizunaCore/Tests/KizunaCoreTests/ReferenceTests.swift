import Foundation
import simd
import Testing

@testable import KizunaCore

/// The Swift port against vectors computed by the reference repo's TypeScript
/// (tools/reference-fixtures.mts).
struct ReferenceTests {
    struct XYZ: Decodable { var x, y, z: Double }
    struct VTSHead: Decodable { var Rotation, Position: XYZ }
    struct Correction: Decodable {
        var placement: PhoneCalibration
        var leanPitchPer10cm: Double
        var pos, userPos, phonePos: Vec3
        var rot, phoneRot: SIMD4<Double>
        var euler, phoneOffset: Euler
        var vts: VTSHead
    }
    struct Frame: Decodable { var rest, lean, up: Vec3; var R: [Double] }
    struct Turn: Decodable {
        struct Outcome: Decodable { var axis: Vec3; var tiltDeg: Double }
        struct Coverage: Decodable { var leftDeg, rightDeg: Double }
        var deltas: [SIMD4<Double>]
        var result: Outcome
        var coverage: Coverage
    }
    struct Face: Decodable {
        struct Profile: Decodable { var ranges: [String: FaceProfile.Range] }
        struct Case: Decodable { var raw, out: [String: Double] }
        var rest, max: [String: Double]
        var profile: Profile
        var cases: [Case]
    }
    struct File: Decodable {
        var corrections: [Correction]
        var frames: [Frame]
        var turns: [Turn]
        var face: Face
        var osc: Data
    }

    static func load() throws -> File {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/reference", withExtension: "json"))
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    static func shapes(_ d: [String: Double]) -> [BlendShape: Double] {
        Dictionary(uniqueKeysWithValues: d.map { (BlendShape(rawValue: $0)!, $1) })
    }

    @Test func correctionMatches() throws {
        for c in try Self.load().corrections {
            let out = Corrector(c.placement, leanPitchPer10cm: c.leanPitchPer10cm)
                .correct(position: c.pos, rotation: Quat(vector: c.rot))
            expectClose(out.userPosition, c.userPos)
            expectClose(out.position, c.phonePos)
            expectClose(out.rotation, Quat(vector: c.phoneRot))
            let e = Euler(out.rotation)
            expectClose(Vec3(e.yaw, e.pitch, e.roll), Vec3(c.euler.yaw, c.euler.pitch, c.euler.roll))
            let o = HeadFrame.phoneOffset(c.placement.r)
            expectClose(Vec3(o.yaw, o.pitch, o.roll), Vec3(c.phoneOffset.yaw, c.phoneOffset.pitch, c.phoneOffset.roll))
        }
    }

    @Test func frameFromALevelLeanMatches() throws {
        for f in try Self.load().frames {
            let r = try HeadFrame.build(rest: f.rest, lean: f.lean, up: f.up, minLean: 0.06).get()
            let expected = Mat3(rows: (0..<3).map { Vec3(f.R[$0 * 3], f.R[$0 * 3 + 1], f.R[$0 * 3 + 2]) })
            expectClose(Quat(r), Quat(expected))
        }
    }

    @Test func turnAxisMatches() throws {
        for t in try Self.load().turns {
            var axis = TurnAxis(minTurnDegrees: 20)
            for d in t.deltas { axis.push(Quat(vector: d)) }
            let m = try axis.result().get()
            expectClose(m.axis, t.result.axis)
            expectClose(m.tiltDegrees, t.result.tiltDeg)
            expectClose(axis.left, t.coverage.leftDeg)
            expectClose(axis.right, t.coverage.rightDeg)
        }
    }

    @Test func faceProfileMatches() throws {
        let face = try Self.load().face
        let profile = FaceProfile(
            neutral: BlendShapes(Self.shapes(face.rest)), tops: Self.shapes(face.max),
            measured: .init(eyesClosed: true, eyesWide: true), createdAt: .now)
        #expect(profile.ranges == face.profile.ranges)
        for c in face.cases {
            let out = profile.apply(BlendShapes(Self.shapes(c.raw)))
            for (name, value) in c.out { expectClose(out[BlendShape(rawValue: name)!], value, 1e-9) }
        }
    }
}
