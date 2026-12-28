import ARKit
import KizunaCore

/// Looks for the arms and hands in the face tracking's camera pictures, on a queue of its own: a detection takes
/// longer than a frame, and the face must not wait for it. Everything but `detector` is confined to
/// the engine's queue.
final class BodyTracker: @unchecked Sendable {
    private let engine: TrackingEngine
    private let queue = DispatchQueue(label: "kizuna.body", qos: .userInitiated)
    /// Only touched on `queue`.
    private let detector = BodyDetector()
    private var isBusy = false
    /// The newest picture that came during a detection. Without it, one that takes just longer than a
    /// frame would halve the rate.
    private var waiting: CVPixelBuffer?
    private var limiter = RateLimiter()

    /// Gets whether 3D detection works here, once that is clear and when it changes.
    private let onSupport: @Sendable (Bool) -> Void
    private var support: Bool?

    init(engine: TrackingEngine, onSupport: @escaping @Sendable (Bool) -> Void) {
        self.engine = engine
        self.onSupport = onSupport
    }

    /// Call for every frame, after the engine got its face.
    func offer(_ frame: ARFrame) {
        guard engine.wantsBody, let ceiling = Self.ceiling else {
            waiting = nil
            return
        }
        guard limiter.take(frame.timestamp, perSecond: min(engine.bodyRate, ceiling)) else { return }
        // Only the picture, not the frame: ARKit stops delivering when too many frames are held.
        if isBusy { waiting = frame.capturedImage } else { detect(frame.capturedImage) }
    }

    private func detect(_ picture: CVPixelBuffer) {
        isBusy = true
        nonisolated(unsafe) let image = picture
        queue.async { [self, upEdge = engine.upEdge, hands = engine.wantsHands] in
            // A failed detection counts as seeing nothing.
            let joints = (try? detector.joints(in: image, upEdge: upEdge, hands: hands)) ?? BodyJoints()
            let finds3D = detector.finds3D
            engine.queue.async { [self] in
                isBusy = false
                if let finds3D, finds3D != support {
                    support = finds3D
                    onSupport(finds3D)
                }
                engine.ingest(joints)
                if let next = waiting {
                    waiting = nil
                    detect(next)
                }
            }
        }
    }

    /// The most detections per second, or nil to pause them. The face matters more, so the arms give way
    /// before iOS slows everything down.
    private static var ceiling: Double? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair: 60
        case .serious: 5
        default: nil
        }
    }
}
