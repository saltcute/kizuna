import simd

/// "Mirror tracking": the avatar moves like the user's reflection, so a raised left arm raises its
/// right one. Everything is reflected across the user's middle, x in every frame used here. Done last,
/// so calibration and the app's own displays keep the real sides.
extension Quat {
    var mirrored: Quat { Quat(ix: imag.x, iy: -imag.y, iz: -imag.z, r: real) }
}

extension Vec3 {
    var mirrored: Vec3 { Vec3(-x, y, z) }
}

extension BlendShapes {
    public var mirrored: BlendShapes {
        var out = BlendShapes()
        for (i, shape) in BlendShape.allCases.enumerated() { out[shape.mirrored] = self[index: i] }
        return out
    }
}

extension UpperBody {
    var mirrored: UpperBody { UpperBody(torsoTurn: -torsoTurn, left: right.mirrored, right: left.mirrored) }
}

extension UpperBody.Arm {
    var mirrored: UpperBody.Arm {
        UpperBody.Arm(
            upper: upper.mirrored, elbow: elbow.mirrored, isTracked: isTracked,
            hand: hand.map {
                UpperBody.Hand(wrist: $0.wrist.mirrored, fingers: $0.fingers.map(\.mirrored), isTracked: $0.isTracked)
            })
    }
}

extension OutputFrame {
    var mirrored: OutputFrame {
        var out = self
        out.pose = CorrectedPose(
            userPosition: pose.userPosition.mirrored, position: pose.position.mirrored, rotation: pose.rotation.mirrored)
        (out.leftEye, out.rightEye) = (rightEye.mirrored, leftEye.mirrored)
        out.blendShapes = blendShapes.mirrored
        out.body = body?.mirrored
        out.lean = lean?.mirrored
        return out
    }
}
