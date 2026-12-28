import simd

/// Where the shoulders and arms are, metres, in the canonical phone frame. Only differences between
/// joints are used, so the origin doesn't matter. Nil means the camera can't see the joint.
public struct BodyJoints: Equatable, Sendable {
    public var leftShoulder: Vec3?
    public var leftElbow: Vec3?
    public var leftWrist: Vec3?
    public var rightShoulder: Vec3?
    public var rightElbow: Vec3?
    public var rightWrist: Vec3?

    public init(
        leftShoulder: Vec3? = nil, leftElbow: Vec3? = nil, leftWrist: Vec3? = nil,
        rightShoulder: Vec3? = nil, rightElbow: Vec3? = nil, rightWrist: Vec3? = nil
    ) {
        self.leftShoulder = leftShoulder
        self.leftElbow = leftElbow
        self.leftWrist = leftWrist
        self.rightShoulder = rightShoulder
        self.rightElbow = rightElbow
        self.rightWrist = rightWrist
    }

    /// What the same person looks like in a mirrored picture: a left arm becomes a right arm.
    public var mirrored: BodyJoints {
        let flip = { (v: Vec3?) in v.map { $0 * Vec3(-1, 1, 1) } }
        return BodyJoints(
            leftShoulder: flip(rightShoulder), leftElbow: flip(rightElbow), leftWrist: flip(rightWrist),
            rightShoulder: flip(leftShoulder), rightElbow: flip(leftElbow), rightWrist: flip(leftWrist))
    }
}

/// Which edge of the screen is up, as the user sees it. The body detector needs an upright picture,
/// however the phone stands.
public enum ScreenEdge: CaseIterable, Sendable {
    case top, right, bottom, left

    /// `up`: the direction against gravity, canonical phone frame.
    public init(up: Vec3) {
        if abs(up.y) >= abs(up.x) {
            self = up.y >= 0 ? .top : .bottom
        } else {
            self = up.x > 0 ? .right : .left
        }
    }

    /// The edge after the phone has moved. Keeps this one until another is clearly up, so that a phone
    /// standing at 45° or lying flat doesn't flicker between two.
    public func next(up: Vec3) -> ScreenEdge {
        let other = ScreenEdge(up: up)
        return simd_dot(up, other.up) > simd_dot(up, self.up) + 0.25 ? other : self
    }

    private var up: Vec3 {
        switch self {
        case .top: Vec3(0, 1, 0)
        case .right: Vec3(1, 0, 0)
        case .bottom: Vec3(0, -1, 0)
        case .left: Vec3(-1, 0, 0)
        }
    }

    /// From the upright picture's axes (x = right in the picture, y = up, z = toward the camera) to
    /// the canonical phone frame. The picture is not mirrored, so its right is the user's left.
    func canonical(_ v: Vec3) -> Vec3 {
        simd_cross(Vec3(0, 0, 1), up) * v.x + up * v.y - Vec3(0, 0, 1) * v.z
    }
}
