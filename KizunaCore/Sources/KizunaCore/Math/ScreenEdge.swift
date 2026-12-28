import simd

/// Which edge of the screen is up, as the user sees it. The canonical phone frame is fixed to the
/// phone, so its y axis points sideways when the phone stands in landscape.
public enum ScreenEdge: CaseIterable, Sendable {
    case top, right, bottom, left

    /// The direction of this edge, canonical phone frame.
    private var direction: Vec3 {
        switch self {
        case .top: Vec3(0, 1, 0)
        case .right: Vec3(1, 0, 0)
        case .bottom: Vec3(0, -1, 0)
        case .left: Vec3(-1, 0, 0)
        }
    }

    /// Turns the phone frame about the screen's normal so that this edge's direction becomes +y.
    var upright: Mat3 {
        let z = Vec3(0, 0, 1)
        return Mat3(rows: [simd_cross(direction, z), direction, z])
    }

    /// The edge after the phone has moved. Keeps this one until another is clearly up, so that a phone
    /// standing at 45° or lying flat doesn't flicker between two.
    /// - Parameters:
    ///   - up: against gravity, canonical phone frame.
    ///   - reference: the value of `up` that counts as `.top`.
    public func next(up: Vec3, reference: Vec3 = Vec3(0, 1, 0)) -> ScreenEdge {
        func fit(_ edge: ScreenEdge) -> Double { simd_dot(edge.upright.transpose * reference, up) }
        let best = Self.allCases.max { fit($0) < fit($1) } ?? self
        return fit(best) > fit(self) + 0.25 ? best : self
    }

    /// From an upright picture's axes (x = right in the picture, y = up, z = toward the camera) to the
    /// canonical phone frame. The picture is not mirrored, so its right is the user's left.
    func canonical(_ v: Vec3) -> Vec3 { fromPicture * v }
    var fromPicture: Mat3 { upright.transpose * HeadFrame.straightOn }
}
