import simd

/// Converts ARKit's transforms to the canonical phone frame. Only needs simd, so it is tested on
/// the Mac without ARKit.
public enum ARKitPose {
    /// Face space (x = the face's own left, y = up, z = out of the face) is the canonical frame
    /// turned 180° about y when the face looks straight at the phone.
    private static let halfTurn = Mat3(diagonal: Vec3(-1, 1, -1))

    /// - Parameters:
    ///   - view: world → camera, for portrait (`ARCamera.viewMatrix(for: .portrait)`).
    ///   - face: `ARFaceAnchor.transform`.
    /// - Returns: The head pose, and the direction against gravity (for a gravity-aligned world).
    public static func head(view: simd_float4x4, face: simd_float4x4) -> (position: Vec3, rotation: Quat, up: Vec3) {
        let m = view * face
        let position = translation(m)
        // Camera space is right-handed with y up, but it is unclear which way z points for the front
        // camera: ARCamera's documentation says out of the screen, while drawing with the view
        // matrix needs a camera looking along −z, at the user. The face is always in front of the
        // screen, so its position tells. A wrong guess would mirror the calibration.
        let toCanonical = position.z < 0 ? halfTurn : .identity
        return (
            toCanonical * position,
            Quat(toCanonical * axes(m) * halfTurn).normalized,
            simd_normalize(toCanonical * simd_double4(view.columns.1).xyz)
        )
    }

    /// An eye's rotation relative to the head (`leftEyeTransform`), canonical axes.
    public static func eye(_ transform: simd_float4x4) -> Quat {
        Quat(halfTurn * axes(transform) * halfTurn).normalized
    }

    private static func translation(_ m: simd_float4x4) -> Vec3 { simd_double4(m.columns.3).xyz }

    private static func axes(_ m: simd_float4x4) -> Mat3 {
        Mat3(
            simd_normalize(simd_double4(m.columns.0).xyz),
            simd_normalize(simd_double4(m.columns.1).xyz),
            simd_normalize(simd_double4(m.columns.2).xyz))
    }
}

extension SIMD4<Double> {
    fileprivate var xyz: Vec3 { Vec3(x, y, z) }
}
