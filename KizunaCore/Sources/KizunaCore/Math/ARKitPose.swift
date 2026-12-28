import simd

/// Converts ARKit's transforms to the canonical phone frame. Only needs simd, so it is tested on
/// the Mac without ARKit.
///
/// ARKit's front camera describes a mirrored world, like a selfie: the portrait view's x and y are
/// the screen's right and top, but the user is at −z although they are in front of the screen. Seen
/// on a phone by comparing the up direction with the motion sensor's (docs/protocols.md). Every
/// matrix is still a proper rotation, so nothing but such a comparison shows it.
public enum ARKitPose {
    /// Undoes the mirroring of the world. Also takes canonical head axes to face axes and undoes the
    /// mirroring of the head, whose own left (+x in face space) is really its right.
    private static let mirror = Mat3(diagonal: Vec3(1, 1, -1))

    /// - Parameters:
    ///   - view: world → camera, for portrait (`ARCamera.viewMatrix(for: .portrait)`).
    ///   - face: `ARFaceAnchor.transform`.
    /// - Returns: The head pose, and the direction against gravity (for a gravity-aligned world).
    public static func head(view: simd_float4x4, face: simd_float4x4) -> (position: Vec3, rotation: Quat, up: Vec3) {
        let m = view * face
        return (
            mirror * translation(m),
            Quat(mirror * axes(m) * mirror).normalized,
            simd_normalize(mirror * simd_double4(view.columns.1).xyz)
        )
    }

    /// An eye's rotation relative to the head (`leftEyeTransform`), canonical axes.
    public static func eye(_ transform: simd_float4x4) -> Quat {
        Quat(mirror * axes(transform) * mirror).normalized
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
