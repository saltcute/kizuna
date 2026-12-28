import ARKit
import KizunaCore

/// Looks for the arms in the face tracking's camera pictures, on a queue of its own: a detection takes
/// longer than a frame, and the face must not wait for it. Everything but `detector` is confined to
/// the engine's queue.
final class BodyTracker: @unchecked Sendable {
    private let engine: TrackingEngine
    private let queue = DispatchQueue(label: "kizuna.body", qos: .userInitiated)
    /// Only touched on `queue`.
    private let detector = BodyDetector()
    private var isBusy = false
    private var notBefore: TimeInterval = 0
    private var upEdge = ScreenEdge.top

    init(engine: TrackingEngine) { self.engine = engine }

    /// Call for every frame. `up` is nil when it isn't known; the last one is kept.
    func offer(_ frame: ARFrame, up: Vec3?) {
        if let up { upEdge = upEdge.next(up: up) }
        guard engine.wantsBody, !isBusy, frame.timestamp >= notBefore, let interval = Self.interval else { return }
        isBusy = true
        notBefore = frame.timestamp + interval
        // Only the picture, not the frame: ARKit stops delivering when too many frames are held.
        nonisolated(unsafe) let image = frame.capturedImage
        queue.async { [self, upEdge] in
            // A failed detection counts as seeing nothing.
            let joints = (try? detector.joints(in: image, upEdge: upEdge)) ?? BodyJoints()
            engine.queue.async { [self] in
                isBusy = false
                engine.ingest(joints)
            }
        }
    }

    /// Seconds between detections, or nil to pause them. The face matters more, so the arms give way
    /// before iOS slows everything down.
    private static var interval: TimeInterval? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair: 1.0 / 20
        case .serious: 1.0 / 5
        default: nil
        }
    }
}
