import ARKit
import ImageIO
import KizunaCore

/// Runs ARKit face tracking and hands every frame to the engine, on the engine's queue.
@MainActor
final class CameraSource {
    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    private let session = ARSession()
    private let delegate: SessionDelegate

    /// `onProblem` gets a message to show, or nil once tracking works again.
    /// `onBody3D` gets whether 3D body detection works on this phone, once that is clear.
    init(
        engine: TrackingEngine, onProblem: @escaping @Sendable (String?) -> Void,
        onBody3D: @escaping @Sendable (Bool) -> Void
    ) {
        delegate = SessionDelegate(engine: engine, onProblem: onProblem, onBody3D: onBody3D)
        session.delegate = delegate
        session.delegateQueue = engine.queue
    }

    func start() {
        let configuration = ARFaceTrackingConfiguration()
        // Calibration needs to know which way is up.
        configuration.worldAlignment = .gravity
        configuration.isLightEstimationEnabled = false
        configuration.maximumNumberOfTrackedFaces = 1
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() { session.pause() }
}

private final class SessionDelegate: NSObject, ARSessionDelegate, Sendable {
    private let engine: TrackingEngine
    private let body: BodyTracker
    private let onProblem: @Sendable (String?) -> Void

    init(
        engine: TrackingEngine, onProblem: @escaping @Sendable (String?) -> Void,
        onBody3D: @escaping @Sendable (Bool) -> Void
    ) {
        self.engine = engine
        body = BodyTracker(engine: engine, onSupport: onBody3D)
        self.onProblem = onProblem
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked else {
            engine.ingest(TrackingFrame(time: frame.timestamp, faceFound: false, position: .zero, rotation: .identity,
                light: CameraLight(frame)))
            body.offer(frame, head: nil)
            return
        }
        // Always portrait, also in landscape: the axes stay fixed to the phone, and the engine works out
        // from gravity how it stands.
        let pose = ARKitPose.head(view: frame.camera.viewMatrix(for: .portrait), face: face.transform)
        engine.ingest(TrackingFrame(
            time: frame.timestamp,
            faceFound: true,
            position: pose.position,
            rotation: pose.rotation,
            up: pose.up,
            // ARKit sees a mirrored face, so its left eye is the user's right one.
            leftEye: ARKitPose.eye(face.rightEyeTransform),
            rightEye: ARKitPose.eye(face.leftEyeTransform),
            blendShapes: BlendShapes(arkit: face.blendShapes),
            light: CameraLight(frame)))
        body.offer(frame, head: pose.position)
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        if (error as? ARError)?.code == .cameraUnauthorized {
            onProblem("Kizuna needs the camera to track your face. Allow it in the Settings app, under Kizuna.")
        } else {
            onProblem(error.localizedDescription)
        }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        onProblem("Another app is using the camera.")
    }

    func sessionInterruptionEnded(_ session: ARSession) { onProblem(nil) }
}

extension CameraLight {
    fileprivate init?(_ frame: ARFrame) {
        guard let iso = (frame.exifData[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first else { return nil }
        self.init(iso: iso.doubleValue, exposure: frame.camera.exposureDuration)
    }
}

extension BlendShapes {
    /// Swaps left and right, because ARKit names the sides of the mirrored face it sees.
    init(arkit values: [ARFaceAnchor.BlendShapeLocation: NSNumber]) {
        self.init()
        for (shape, location) in BlendShape.arkitLocations { self[shape] = values[location]?.doubleValue ?? 0 }
    }
}

extension BlendShape {
    fileprivate static let arkitLocations = allCases.map { ($0, $0.mirrored.arkitLocation) }

    /// Spelled out, because ARKit's strings (`eyeBlink_L`) differ from its property names, and so the
    /// compiler notices a missing shape.
    private var arkitLocation: ARFaceAnchor.BlendShapeLocation {
        switch self {
        case .eyeBlinkLeft: .eyeBlinkLeft
        case .eyeLookDownLeft: .eyeLookDownLeft
        case .eyeLookInLeft: .eyeLookInLeft
        case .eyeLookOutLeft: .eyeLookOutLeft
        case .eyeLookUpLeft: .eyeLookUpLeft
        case .eyeSquintLeft: .eyeSquintLeft
        case .eyeWideLeft: .eyeWideLeft
        case .eyeBlinkRight: .eyeBlinkRight
        case .eyeLookDownRight: .eyeLookDownRight
        case .eyeLookInRight: .eyeLookInRight
        case .eyeLookOutRight: .eyeLookOutRight
        case .eyeLookUpRight: .eyeLookUpRight
        case .eyeSquintRight: .eyeSquintRight
        case .eyeWideRight: .eyeWideRight
        case .jawForward: .jawForward
        case .jawRight: .jawRight
        case .jawLeft: .jawLeft
        case .jawOpen: .jawOpen
        case .mouthClose: .mouthClose
        case .mouthFunnel: .mouthFunnel
        case .mouthPucker: .mouthPucker
        case .mouthLeft: .mouthLeft
        case .mouthRight: .mouthRight
        case .mouthSmileLeft: .mouthSmileLeft
        case .mouthSmileRight: .mouthSmileRight
        case .mouthFrownLeft: .mouthFrownLeft
        case .mouthFrownRight: .mouthFrownRight
        case .mouthDimpleLeft: .mouthDimpleLeft
        case .mouthDimpleRight: .mouthDimpleRight
        case .mouthStretchLeft: .mouthStretchLeft
        case .mouthStretchRight: .mouthStretchRight
        case .mouthRollLower: .mouthRollLower
        case .mouthRollUpper: .mouthRollUpper
        case .mouthShrugLower: .mouthShrugLower
        case .mouthShrugUpper: .mouthShrugUpper
        case .mouthPressLeft: .mouthPressLeft
        case .mouthPressRight: .mouthPressRight
        case .mouthLowerDownLeft: .mouthLowerDownLeft
        case .mouthLowerDownRight: .mouthLowerDownRight
        case .mouthUpperUpLeft: .mouthUpperUpLeft
        case .mouthUpperUpRight: .mouthUpperUpRight
        case .browDownLeft: .browDownLeft
        case .browDownRight: .browDownRight
        case .browInnerUp: .browInnerUp
        case .browOuterUpLeft: .browOuterUpLeft
        case .browOuterUpRight: .browOuterUpRight
        case .cheekPuff: .cheekPuff
        case .cheekSquintLeft: .cheekSquintLeft
        case .cheekSquintRight: .cheekSquintRight
        case .noseSneerLeft: .noseSneerLeft
        case .noseSneerRight: .noseSneerRight
        case .tongueOut: .tongueOut
        }
    }
}
