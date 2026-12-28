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
    private var waiting: Shot?

    private struct Shot {
        var image: CVPixelBuffer
        var focal: Double
        var measured: (depth: AVDepthData, head: Vec3)?
    }

    /// Only about every fourth frame has depth. Kept for the frames between, with the head's position
    /// at that moment, or a lower rate could miss it every time.
    private var latest: (depth: AVDepthData, head: Vec3, time: TimeInterval)?
    private var limiter = RateLimiter()

    /// Gets whether 3D detection works here, once that is clear and when it changes.
    private let onSupport: @Sendable (Bool) -> Void
    private var support: Bool?

    init(engine: TrackingEngine, onSupport: @escaping @Sendable (Bool) -> Void) {
        self.engine = engine
        self.onSupport = onSupport
    }

    /// Call for every frame, after the engine got its face.
    /// - Parameter head: the raw head position in it, if a face was found.
    func offer(_ frame: ARFrame, head: Vec3?) {
        guard engine.wantsBody, let ceiling = Self.ceiling else {
            waiting = nil
            latest = nil
            return
        }
        if let depth = frame.capturedDepthData { latest = head.map { (depth, $0, frame.timestamp) } }
        guard limiter.take(frame.timestamp, perSecond: min(engine.bodyRate, ceiling)) else { return }
        // Only the picture, not the frame: ARKit stops delivering when too many frames are held.
        let shot = Shot(
            image: frame.capturedImage,
            focal: Double(frame.camera.intrinsics.columns.0.x) / frame.camera.imageResolution.width,
            measured: latest.flatMap { frame.timestamp - $0.time < 0.08 ? ($0.depth, $0.head) : nil })
        if isBusy { waiting = shot } else { detect(shot) }
    }

    private func detect(_ picture: Shot) {
        isBusy = true
        nonisolated(unsafe) let shot = picture
        queue.async { [self, upEdge = engine.upEdge, hands = engine.wantsHands] in
            let depth = shot.measured.map {
                DepthPicture(map: $0.depth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32).depthDataMap, focal: shot.focal)
            }
            // A failed detection counts as seeing nothing.
            let joints = (try? detector.joints(in: shot.image, upEdge: upEdge, hands: hands, depth: depth)) ?? BodyJoints()
            let finds3D = detector.finds3D
            engine.queue.async { [self] in
                isBusy = false
                if let finds3D, finds3D != support {
                    support = finds3D
                    onSupport(finds3D)
                }
                engine.ingest(joints, head: shot.measured?.head)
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
