import Foundation
import simd

public struct VMCSettings: Equatable, Sendable, Codable {
    public enum Naming: String, CaseIterable, Sendable, Codable {
        /// `EyeBlinkLeft`: the usual clip names on VRM models with Perfect Sync.
        case pascalCase
        /// `eyeBlinkLeft`: ARKit's names.
        case camelCase
    }

    public var enabled = false
    public var host = ""
    /// 39539 is the protocol's usual receiving port. The reference repo used 39540 with VNyan.
    public var port: UInt16 = 39539
    /// The spec says names are case-sensitive, so this has to match the model.
    public var naming = Naming.pascalCase
    /// Turn the head offset into a lean of the Spine bone. VMC has no head position, so without
    /// this only rotation and expressions reach the avatar. Needs a calibration.
    public var bodyLean = true
    public var bodyLeanStrength = 1.0
    /// Without a measurement: how much of the head's offset moves the whole avatar (0–1); the rest leans it. The head's
    /// position alone can't tell a lean from a chair that rolls.
    public var bodyMove = 0.7
    /// Also send LeftEye/RightEye bones. Off by default: Perfect Sync models already move the eyes
    /// with the eyeLook shapes, and both together would double the gaze.
    public var eyeBones = false
    /// Also track the arms and the turn of the torso, and send them as bones. Off by default: it
    /// costs battery and heat, and the camera has to see the elbows.
    public var upperBody = false
    /// With the upper body, also the wrists and fingers.
    public var hands = true
    public var flips = AxisFlips()

    public init() {}
}

/// Virtual Motion Capture protocol (https://protocol.vmc.info/english), sending side.
public enum VMC {
    /// Hips to head, metres: how far the head moves for a given lean angle.
    static let torsoLength = 0.5

    /// Canonical phone frame → Unity (left-handed; x = avatar's right, y = up, z = avatar's front).
    /// The avatar faces the user's forward, which is −z in the canonical frame, so this is a
    /// reflection of z.
    static func unity(_ q: Quat) -> Quat { Quat(ix: -q.imag.x, iy: -q.imag.y, iz: q.imag.z, r: q.real) }

    /// User frame (x = the user's left) → Unity: a reflection of x.
    static func unity(user q: Quat) -> Quat { Quat(ix: q.imag.x, iy: -q.imag.y, iz: -q.imag.z, r: q.real) }

    public static func messages(_ frame: OutputFrame, settings: VMCSettings) -> [OSC.Message] {
        var out: [OSC.Message] = [
            // loaded, calibration state (3 = calibrated, 0 = not), calibration mode, tracking status
            OSC.Message("/VMC/Ext/OK", [
                .int(1), .int(frame.isCalibrated ? 3 : 0), .int(0), .int(frame.faceFound ? 1 : 0),
            ]),
            OSC.Message("/VMC/Ext/T", [.float(Float(frame.time.truncatingRemainder(dividingBy: 86400)))]),
        ]

        // Always, or the avatar would stay where it was when this is turned down to 0.
        let user = frame.isCalibrated ? frame.pose.userPosition : .zero
        let leaning = frame.isCalibrated ? frame.lean ?? user * (1 - settings.bodyMove) : .zero
        let moved = settings.flips.apply(position: user - leaning)
        out.append(pose("/VMC/Ext/Root/Pos", "root", .identity, at: Vec3(-moved.x, 0, moved.z)))

        let head = unity(settings.flips.apply(Euler(frame.pose.rotation)).quaternion)
        var spine = settings.bodyLean && frame.isCalibrated ? lean(leaning, settings) : .identity
        if let body = frame.body {
            spine = spine * unity(user: Quat(angle: body.torsoTurn * degreesToRadians, axis: Vec3(0, 1, 0)))
        }
        if settings.bodyLean || frame.body != nil { out.append(bone("Spine", spine)) }
        // The tracked rotation is the head's in the room. Bones are relative to their parent, so take
        // the spine's lean back out or the head would lean twice.
        out.append(bone("Head", spine.conjugate * head))
        if let body = frame.body {
            for (side, arm) in [("Left", body.left), ("Right", body.right)] {
                out.append(bone(side + "UpperArm", spine.conjugate * unity(user: arm.upper)))
                out.append(bone(side + "LowerArm", unity(user: arm.elbow)))
                guard let hand = arm.hand else { continue }
                out.append(bone(side + "Hand", unity(user: hand.wrist)))
                for finger in FingerBone.allCases {
                    out.append(bone(side + finger.boneName, unity(user: hand.fingers[finger.rawValue])))
                }
            }
        }
        if settings.eyeBones {
            out.append(bone("LeftEye", unity(frame.leftEye)))
            out.append(bone("RightEye", unity(frame.rightEye)))
        }

        for (i, shape) in BlendShape.allCases.enumerated() {
            let name = settings.naming == .pascalCase ? shape.pascalName : shape.rawValue
            let value = frame.blendShapes[index: i]
            out.append(OSC.Message("/VMC/Ext/Blend/Val", [.string(name), .float(value.isFinite ? Float(value) : 0)]))
        }
        // Receivers hold the values until this arrives, so it goes last.
        out.append(OSC.Message("/VMC/Ext/Blend/Apply"))
        return out
    }

    /// The spine rotation that carries the head from above the hips to its offset.
    private static func lean(_ user: Vec3, _ settings: VMCSettings) -> Quat {
        let p = settings.flips.apply(position: user) * settings.bodyLeanStrength
        return simd_quaternion(Vec3(0, 1, 0), simd_normalize(Vec3(-p.x, torsoLength, p.z)))
    }

    private static func bone(_ name: String, _ q: Quat) -> OSC.Message {
        pose("/VMC/Ext/Bone/Pos", name, q, at: .zero)
    }

    private static func pose(_ address: String, _ name: String, _ q: Quat, at p: Vec3) -> OSC.Message {
        let v = q.vector
        return OSC.Message(address, [
            .string(name), .float(Float(p.x)), .float(Float(p.y)), .float(Float(p.z)),
            .float(Float(v.x)), .float(Float(v.y)), .float(Float(v.z)), .float(Float(v.w)),
        ])
    }
}
