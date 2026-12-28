import Foundation
import simd

/// Things that happen once, in order.
public enum EngineEvent: Equatable, Sendable {
    case headStep(HeadCalibrator.Step)
    case faceStep(FaceCalibrator.Step)
    /// A pose or expression was captured.
    case captured
    /// On success the engine is already using the result; the receiver stores it.
    case headFinished(Result<HeadCalibrator.Capture, CalibrationFailure>)
    case faceFinished(Result<FaceProfile, CalibrationFailure>)
    case cancelled
}

public struct BodyStatus: Equatable, Sendable {
    public var leftArm: Bool
    public var rightArm: Bool
    /// Nil when hands aren't tracked.
    public var leftHand: Bool?
    public var rightHand: Bool?
    public var detectionsPerSecond: Double
}

/// The state to draw, about 15 times a second.
public struct EngineSnapshot: Sendable {
    public var time: TimeInterval
    public var faceFound: Bool
    public var framesPerSecond: Double
    public var rawPosition: Vec3
    public var rawRotation: Euler
    /// Head offset from neutral if the phone were straight ahead: what an uncalibrated receiver
    /// sees. Axes: the user's left, up, forward.
    public var rawOffset: Vec3
    /// The same offset, corrected; nil without a calibration.
    public var correctedOffset: Vec3?
    public var rotation: Euler
    public var rawShapes: BlendShapes
    public var shapes: BlendShapes
    public var calibration: CalibrationProgress?
    /// Nil when the output is off.
    public var vts: OutputStatus?
    public var vmc: OutputStatus?
    /// Nil when the upper body isn't tracked.
    public var body: BodyStatus?
    public var phoneMayHaveMoved: Bool
    /// The camera's settings while it is too dark for steady tracking, else nil.
    public var lowLight: CameraLight?
}

/// Source → correction → outputs. Runs on its own serial queue, which is also the queue ARKit and
/// the sockets call back on, so a frame goes out without changing threads.
public actor TrackingEngine {
    public nonisolated let queue = DispatchSerialQueue(label: "kizuna.engine", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public nonisolated let events: AsyncStream<EngineEvent>
    public nonisolated let snapshots: AsyncStream<EngineSnapshot>
    private let eventSink: AsyncStream<EngineEvent>.Continuation
    private let snapshotSink: AsyncStream<EngineSnapshot>.Continuation
    private static let snapshotInterval: TimeInterval = 1.0 / 15

    private enum Running {
        case head(HeadCalibrator)
        case face(FaceCalibrator)
    }

    private var settings: Settings
    private var calibration: PhoneCalibration
    /// For the phone as it stands now, see `edge`.
    private var corrector: Corrector
    /// Which edge is up, and how far the phone was turned since it was calibrated. The same without a
    /// calibration.
    private var edge = ScreenEdge.top
    private var turn = ScreenEdge.top
    private var face: FaceProfile?
    private var running: Running?
    private var moved = PhoneMovedDetector()
    private var gesture = EyesClosedGesture()
    private var lowLight = LowLightDetector()
    private var smoother = HeadSmoother()
    private var body = UpperBodySolver()
    private var leaning = LeanEstimator()
    private var bodyCalibrator = BodyCalibrator()
    /// Still sent for a moment after the upper body is turned off, until the arms are down: receivers
    /// keep the last pose they got.
    private var bodyRestsAt: TimeInterval?
    private var bodyTimes: [TimeInterval] = []

    private var isStarted = false
    /// Changes whenever the outputs are reopened, so an overtaken reopen can tell.
    private var generation = 0
    /// Holds a member for every listening socket that hasn't finished closing.
    private let closingSockets = DispatchGroup()
    private var vts: VTSSender?
    private var vmc: VMCSender?
    private var vtsError: String?
    private var vmcError: String?
    private let clockStart = ContinuousClock.now

    private var lastFrame: TrackingFrame?
    private var lastSnapshot: TimeInterval = -.infinity
    private var frameTimes: [TimeInterval] = []
    /// Slow running mean of the head position, to centre the plots before there is a calibration.
    private var averagePosition: Vec3?
    private var syntheticRate = RateLimiter()
    private var synthetic: (face: SyntheticFace, timer: DispatchSourceTimer)?

    public init(settings: Settings = Settings(), calibration: PhoneCalibration = .identity, face: FaceProfile? = nil) {
        self.settings = settings
        self.calibration = calibration
        self.face = face
        leaning = LeanEstimator(calibration.body)
        corrector = Corrector(calibration, leanPitchPer10cm: settings.calibration.leanPitchPer10cm)
        (events, eventSink) = AsyncStream.makeStream()
        (snapshots, snapshotSink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    // MARK: Control

    /// Open the outputs. iOS takes sockets away from suspended apps, so stop in the background and
    /// start again in the foreground.
    public func start() async {
        isStarted = true
        await reopenOutputs()
    }

    public func stop() async {
        isStarted = false
        cancelCalibration()
        stopSyntheticFace()
        await reopenOutputs()
    }

    public func apply(_ new: Settings) async {
        let old = settings
        settings = new
        updateCorrector()
        let sameSockets = old.vts.enabled == new.vts.enabled && old.vts.port == new.vts.port
            && old.vmc.enabled == new.vmc.enabled && old.vmc.host == new.vmc.host && old.vmc.port == new.vmc.port
        if sameSockets {
            vts?.settings = new.vts
            vmc?.settings = new.vmc
        } else {
            await reopenOutputs()
        }
    }

    public func use(_ calibration: PhoneCalibration) {
        self.calibration = calibration
        turn = calibration.isCalibrated ? .top : edge
        updateCorrector()
        smoother.reset()
        moved = PhoneMovedDetector()
        leaning = LeanEstimator(calibration.body)
    }

    private func updateCorrector() {
        corrector = Corrector(calibration.turned(turn), leanPitchPer10cm: settings.calibration.leanPitchPer10cm)
    }

    /// Follow a phone that is turned between portrait and landscape.
    private func followTurn(_ up: Vec3) {
        edge = edge.next(up: up)
        // An old calibration without gravity can't tell, so it stays as it is.
        let new = !calibration.isCalibrated ? edge : calibration.up.map { turn.next(up: up, reference: $0) } ?? .top
        guard new != turn else { return }
        turn = new
        updateCorrector()
        smoother.reset()
    }

    public func use(_ face: FaceProfile?) { self.face = face }

    public func dismissPhoneMoved() { moved.dismiss() }

    public func startHeadCalibration() {
        guard let now = lastFrame?.time else { return }
        let calibrator = HeadCalibrator(settings: settings.calibration, now: now)
        running = .head(calibrator)
        bodyCalibrator = BodyCalibrator()
        emit(.headStep(calibrator.step))
    }

    public func startFaceCalibration() {
        guard let now = lastFrame?.time else { return }
        let calibrator = FaceCalibrator(settings: settings.calibration, now: now)
        running = .face(calibrator)
        emit(.faceStep(calibrator.step))
    }

    public func cancelCalibration() {
        guard running != nil else { return }
        running = nil
        emit(.cancelled)
    }

    /// Feed made-up frames at 60 fps instead of the camera's.
    public func startSyntheticFace(_ face: SyntheticFace = SyntheticFace()) {
        stopSyntheticFace()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60)
        timer.setEventHandler { [weak self] in self?.assumeIsolated { $0.syntheticTick() } }
        synthetic = (face, timer)
        timer.activate()
    }

    private func stopSyntheticFace() {
        synthetic?.timer.cancel()
        synthetic = nil
    }

    private func syntheticTick() {
        let now = now()
        guard let frame = synthetic?.face.frame(at: now) else { return }
        if tracksBody, syntheticRate.take(now, perSecond: clampedBodyRate), let joints = synthetic?.face.body(at: now) {
            process(joints, head: lastFrame?.position)
        }
        process(frame)
    }

    // MARK: Frames

    /// Handle one raw frame. Must be called on `queue`.
    public nonisolated func ingest(_ frame: TrackingFrame) {
        assumeIsolated { $0.process(frame) }
    }

    /// Which edge of the screen is up. Must be called on `queue`.
    public nonisolated var upEdge: ScreenEdge { assumeIsolated { $0.edge } }

    /// Whether anyone needs `ingest(_: BodyJoints)`. Must be called on `queue`.
    public nonisolated var wantsBody: Bool { assumeIsolated { $0.tracksBody } }

    /// Whether `ingest(_: BodyJoints)` should come with hands. Must be called on `queue`.
    public nonisolated var wantsHands: Bool { assumeIsolated { $0.settings.vmc.hands } }

    /// How often to look for the body, times per second. Must be called on `queue`.
    public nonisolated var bodyRate: Double { assumeIsolated { $0.clampedBodyRate } }

    private var clampedBodyRate: Double {
        Double(min(max(settings.bodyRate, Settings.bodyRates.lowerBound), Settings.bodyRates.upperBound))
    }

    /// Handle one result of the body detector, whenever it is ready. Must be called on `queue`.
    /// - Parameter head: the raw head position in the same picture, if the face was found.
    public nonisolated func ingest(_ joints: BodyJoints, head: Vec3? = nil) {
        assumeIsolated { $0.process(joints, head: head) }
    }

    private var tracksBody: Bool { settings.tracksBody }

    private func process(_ joints: BodyJoints, head: Vec3? = nil) {
        // A detection can finish after the setting was turned off, or before the first frame.
        guard tracksBody, let now = lastFrame?.time else { return }
        bodyTimes.append(now)
        let arms = settings.mirrorBody ? joints.mirrored(edge) : joints
        if let head, let chest = joints.chest, case .head = running {
            let flip = { (p: Vec3) in self.settings.inputFlips.apply(position: p) }
            let across = arms.torsoTurnIsKnown ? arms.leftShoulder.flatMap { l in arms.rightShoulder.map { l - $0 } } : nil
            bodyCalibrator.push(head: flip(head), chest: flip(chest), across: across, at: now)
        }
        if let head, let chest = joints.chest, calibration.isCalibrated {
            let c = corrector.calibration
            let user = { (p: Vec3) in c.r * (self.settings.inputFlips.apply(position: p) - c.p0) }
            leaning.push(head: user(head), shoulders: user(chest), at: now)
        }
        body.push(
            arms, r: corrector.calibration.r, restTurn: calibration.body?.torsoTurn ?? 0, at: now)
    }

    private func upperBody(at now: TimeInterval) -> UpperBody? {
        bodyTimes.removeAll { $0 < now - 1 }
        if tracksBody {
            bodyRestsAt = now + UpperBodySolver.hold + 2
        } else if now > bodyRestsAt ?? -.infinity {
            body = UpperBodySolver()
            return nil
        }
        return body.pose(at: now, hands: settings.vmc.hands)
    }

    private func process(_ raw: TrackingFrame) {
        var frame = raw
        if settings.inputFlips != AxisFlips() {
            frame.position = settings.inputFlips.apply(position: raw.position)
            frame.rotation = settings.inputFlips.apply(Euler(raw.rotation)).quaternion
        }
        if !frame.faceFound, let last = lastFrame {
            // Without a face there is nothing new to say: hold the last pose, as receivers expect.
            frame.position = last.position
            frame.rotation = last.rotation
            frame.up = last.up
            frame.leftEye = last.leftEye
            frame.rightEye = last.rightEye
            frame.blendShapes = last.blendShapes
        }
        lastFrame = frame
        followTurn(frame.up)
        frameTimes.append(frame.time)
        frameTimes.removeAll { $0 < frame.time - 1 }
        if frame.faceFound {
            averagePosition = averagePosition.map { $0 + (frame.position - $0) * 0.005 } ?? frame.position
        }

        moved.push(frame, calibration: calibration)
        lowLight.push(frame.light, at: frame.time)
        let wantsCalibration = gesture.push(frame)
        advanceCalibration(frame)
        if wantsCalibration && settings.eyesClosedGesture && running == nil { startHeadCalibration() }

        let pose = corrector.correct(position: frame.position, rotation: frame.rotation)
        var output = OutputFrame(
            time: frame.time, faceFound: frame.faceFound, pose: pose, isCalibrated: calibration.isCalibrated,
            leftEye: frame.leftEye, rightEye: frame.rightEye,
            blendShapes: settings.calibration.applyFaceProfile
                ? face?.apply(frame.blendShapes) ?? frame.blendShapes : frame.blendShapes,
            body: upperBody(at: frame.time))
        smoother.apply(to: &output, strength: settings.smoothing)
        if tracksBody && calibration.isCalibrated {
            output.lean = leaning.lean(output.pose.userPosition, share: 1 - settings.vmc.bodyMove, at: frame.time)
        }
        let sent = settings.mirrorTracking ? output.mirrored : output
        vts?.send(sent, at: now())
        vmc?.send(sent)

        if frame.time - lastSnapshot >= Self.snapshotInterval {
            lastSnapshot = frame.time
            snapshotSink.yield(snapshot(frame, output))
        }
    }

    private func advanceCalibration(_ frame: TrackingFrame) {
        switch running {
        case nil:
            return
        case .head(var calibrator):
            let events = calibrator.push(frame)
            running = .head(calibrator)
            for event in events {
                switch event {
                case .step(let step): emit(.headStep(step))
                case .captured(let step):
                    bodyCalibrator.captured(step, at: frame.time)
                    emit(.captured)
                case .finished(var result):
                    running = nil
                    if case .success(var capture) = result {
                        capture.calibration.body = bodyCalibrator.result(r: capture.calibration.r)
                        use(capture.calibration)
                        result = .success(capture)
                    }
                    emit(.headFinished(result))
                }
            }
        case .face(var calibrator):
            let events = calibrator.push(frame)
            running = .face(calibrator)
            for event in events {
                switch event {
                case .step(let step): emit(.faceStep(step))
                case .captured: emit(.captured)
                case .finished(let result):
                    running = nil
                    if case .success(let profile) = result { use(profile) }
                    emit(.faceFinished(result))
                }
            }
        }
    }

    private func emit(_ event: EngineEvent) {
        switch event {
        case .headStep(let step): synthetic?.face.perform(step.act)
        case .faceStep(let step): synthetic?.face.perform(step.act)
        case .headFinished, .faceFinished, .cancelled: synthetic?.face.perform(.idle)
        case .captured: break
        }
        eventSink.yield(event)
    }

    private func snapshot(_ frame: TrackingFrame, _ output: OutputFrame) -> EngineSnapshot {
        let neutral = calibration.isCalibrated ? corrector.calibration.p0 : averagePosition ?? frame.position
        let progress: CalibrationProgress? =
            switch running {
            case nil: nil
            case .head(let c): c.progress
            case .face(let c): c.progress
            }
        return EngineSnapshot(
            time: frame.time,
            faceFound: frame.faceFound,
            framesPerSecond: Double(frameTimes.count),
            rawPosition: frame.position,
            rawRotation: Euler(Quat(edge.upright) * frame.rotation),
            rawOffset: HeadFrame.straightOn * edge.upright * (frame.position - neutral),
            correctedOffset: calibration.isCalibrated ? output.pose.userPosition : nil,
            rotation: Euler(output.pose.rotation),
            rawShapes: frame.blendShapes,
            shapes: output.blendShapes,
            calibration: progress,
            vts: settings.vts.enabled ? vts?.status ?? OutputStatus(error: vtsError) : nil,
            vmc: settings.vmc.enabled ? vmc?.status ?? OutputStatus(error: vmcError) : nil,
            body: !tracksBody ? nil : output.body.map {
                BodyStatus(
                    leftArm: $0.left.isTracked, rightArm: $0.right.isTracked,
                    leftHand: $0.left.hand?.isTracked, rightHand: $0.right.hand?.isTracked,
                    detectionsPerSecond: Double(bodyTimes.count))
            },
            phoneMayHaveMoved: moved.mayHaveMoved && running == nil,
            lowLight: lowLight.isDark ? frame.light : nil)
    }

    // MARK: Outputs

    private func now() -> TimeInterval {
        let d = (ContinuousClock.now - clockStart).components
        return Double(d.seconds) + Double(d.attoseconds) * 1e-18
    }

    private func reopenOutputs() async {
        generation += 1
        let mine = generation
        if let vts {
            closingSockets.enter()
            vts.close { [closingSockets] in closingSockets.leave() }
        }
        vts = nil
        vmc = nil
        vtsError = nil
        vmcError = nil
        // The port is only free again once the old socket has really closed.
        await withCheckedContinuation { continuation in
            closingSockets.notify(queue: .global()) { continuation.resume() }
        }
        guard mine == generation, isStarted else { return }

        if settings.vts.enabled {
            do {
                vts = try VTSSender(settings: settings.vts, queue: queue) { [weak self] data, sender in
                    self?.assumeIsolated { $0.vts?.receive(data, from: sender, at: $0.now()) }
                }
            } catch {
                vtsError = OutputStatus.message(for: error)
            }
        }
        if settings.vmc.enabled {
            let destination = await Self.resolve(settings.vmc.host, port: settings.vmc.port)
            guard mine == generation, isStarted else { return }
            guard let destination else {
                vmcError = settings.vmc.host.isEmpty
                    ? "Enter the PC's IP address in Settings." : "Can't find \(settings.vmc.host)."
                return
            }
            do {
                vmc = try VMCSender(settings: settings.vmc, destination: destination, queue: queue)
            } catch {
                vmcError = OutputStatus.message(for: error)
            }
        }
    }

    /// Looking up a name can block for seconds, so not on the engine's queue.
    private static func resolve(_ host: String, port: UInt16) async -> Endpoint? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Endpoint.resolve(host, port: port))
            }
        }
    }
}
