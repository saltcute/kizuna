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
    /// Rotations lead to the canonical phone frame.
    public var leftHand: HandPose?
    public var rightHand: HandPose?
    /// False when the shoulders' depth isn't measured.
    public var torsoTurnIsKnown = true
    /// The point between the shoulders, measured with the depth camera: unlike the joints, from the same
    /// origin as the head's position.
    public var chest: Vec3?

    public init(
        leftShoulder: Vec3? = nil, leftElbow: Vec3? = nil, leftWrist: Vec3? = nil,
        rightShoulder: Vec3? = nil, rightElbow: Vec3? = nil, rightWrist: Vec3? = nil,
        leftHand: HandPose? = nil, rightHand: HandPose? = nil
    ) {
        self.leftShoulder = leftShoulder
        self.leftElbow = leftElbow
        self.leftWrist = leftWrist
        self.rightShoulder = rightShoulder
        self.rightElbow = rightElbow
        self.rightWrist = rightWrist
        self.leftHand = leftHand
        self.rightHand = rightHand
    }

    /// What the same person looks like in a mirrored picture: a left arm becomes a right arm.
    /// `upEdge` tells what is sideways.
    func mirrored(_ upEdge: ScreenEdge) -> BodyJoints {
        let sideways = upEdge.upright.transpose * Mat3(diagonal: Vec3(-1, 1, 1)) * upEdge.upright
        let flip = { (v: Vec3?) in v.map { sideways * $0 } }
        var out = BodyJoints(
            leftShoulder: flip(rightShoulder), leftElbow: flip(rightElbow), leftWrist: flip(rightWrist),
            rightShoulder: flip(leftShoulder), rightElbow: flip(leftElbow), rightWrist: flip(leftWrist),
            leftHand: rightHand?.mirrored(sideways), rightHand: leftHand?.mirrored(sideways))
        out.torsoTurnIsKnown = torsoTurnIsKnown
        out.chest = flip(chest)
        return out
    }
}
