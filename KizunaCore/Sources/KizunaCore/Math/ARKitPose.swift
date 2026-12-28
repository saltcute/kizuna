import simd

/// Converts ARKit's transforms to the canonical phone frame. Only needs simd, so it is tested on
/// the Mac without ARKit.
public enum ARKitPose {
    /// ARKit's camera space (x = right in the camera's own picture, y = up, camera looking along −z)
    /// and face space (x = the face's own left, y = up, z = out of the face) are both the canonical
    /// frame turned 180° about y. A face looking straight at the phone is the identity in each.
    private static let halfTurn = Mat3(diagonal: Vec3(-1, 1, -1))

    /// - Parameters:
    ///   - view: world → camera, for portrait (`ARCamera.viewMatrix(for: .portrait)`).
    ///   - face: `ARFaceAnchor.transform`.
    public static func head(view: simd_float4x4, face: simd_float4x4) -> (position: Vec3, rotation: Quat) {
        let m = view * face
        return (halfTurn * translation(m), rotation(m))
    }

    /// The direction against gravity in the canonical frame, for a gravity-aligned ARKit world.
    public static func up(view: simd_float4x4) -> Vec3 {
        simd_normalize(halfTurn * Vec3(simd_double4(view.columns.1).xyz))
    }

    /// An eye's rotation relative to the head (`leftEyeTransform`), canonical axes.
    public static func eye(_ transform: simd_float4x4) -> Quat { rotation(transform) }

    private static func translation(_ m: simd_float4x4) -> Vec3 { simd_double4(m.columns.3).xyz }

    private static func rotation(_ m: simd_float4x4) -> Quat {
        let r = Mat3(
            simd_normalize(simd_double4(m.columns.0).xyz),
            simd_normalize(simd_double4(m.columns.1).xyz),
            simd_normalize(simd_double4(m.columns.2).xyz))
        return Quat(halfTurn * r * halfTurn).normalized
    }
}

extension SIMD4<Double> {
    fileprivate var xyz: Vec3 { Vec3(x, y, z) }
}
