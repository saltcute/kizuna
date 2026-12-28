import Foundation

/// One raw frame in the canonical phone frame (see HeadFrame.swift).
public struct TrackingFrame: Sendable {
    /// Seconds on a monotonic clock.
    public var time: TimeInterval
    public var faceFound: Bool
    /// Metres.
    public var position: Vec3
    public var rotation: Quat
    /// Which way is up, against gravity.
    public var up: Vec3
    /// Each eye's rotation relative to the head.
    public var leftEye: Quat
    public var rightEye: Quat
    public var blendShapes: BlendShapes
    /// Nil if the camera doesn't tell.
    public var light: CameraLight?

    public init(
        time: TimeInterval, faceFound: Bool, position: Vec3, rotation: Quat, up: Vec3 = Vec3(0, 1, 0),
        leftEye: Quat = .identity, rightEye: Quat = .identity, blendShapes: BlendShapes = BlendShapes(),
        light: CameraLight? = nil
    ) {
        self.time = time
        self.faceFound = faceFound
        self.position = position
        self.rotation = rotation
        self.up = up
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.blendShapes = blendShapes
        self.light = light
    }
}

/// One corrected frame, ready to send: as a straight-on phone would report it.
public struct OutputFrame: Sendable {
    public var time: TimeInterval
    public var faceFound: Bool
    public var pose: CorrectedPose
    /// False without a calibration; then `pose.userPosition` has no meaning.
    public var isCalibrated: Bool
    public var leftEye: Quat
    public var rightEye: Quat
    public var blendShapes: BlendShapes
    /// Nil when the upper body isn't tracked.
    public var body: UpperBody?
    /// The part of `pose.userPosition` that is leaning; the rest is moving. Nil if it can't be told.
    public var lean: Vec3?
}
