import KizunaCore
import Network
import SwiftUI

/// The app's state on the main actor: what the engine reports, and what is saved.
@MainActor
@Observable
final class AppModel {
    enum CalibrationKind: Equatable {
        case position, face

        var title: String {
            switch self {
            case .position: "Position calibration"
            case .face: "Face calibration"
            }
        }
    }

    /// The calibration on screen, from its first prompt until its result is dismissed.
    struct Calibration: Equatable {
        enum Outcome: Equatable {
            case succeeded(String)
            case failed(String)
        }
        var kind: CalibrationKind
        var outcome: Outcome?
    }

    struct TrailPoint {
        var time: TimeInterval
        var raw: Vec3
        var corrected: Vec3?
    }

    static let trailSeconds: TimeInterval = 2

    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save(settings, as: "settings")
            if settings.tracksBody && !oldValue.tracksBody && bodyIsLimited { warnsOfLimitedBody = true }
            Task { [engine, settings] in await engine.apply(settings) }
        }
    }
    private(set) var placements: PlacementList
    private(set) var face: FaceProfile?

    /// Nil while no frames arrive.
    private(set) var snapshot: EngineSnapshot?
    private(set) var trail: [TrailPoint] = []
    private(set) var calibration: Calibration?
    /// Why the camera isn't tracking.
    private(set) var cameraProblem: String?
    private(set) var saveProblem: String?
    private(set) var phoneAddresses: [LocalAddress.Entry] = []
    /// The Wi-Fi address, which the user types into the PC app.
    var phoneAddress: String? { phoneAddresses.first { $0.interface == "en0" }?.address }
    /// Shows the warning that this phone can only track the body roughly.
    var warnsOfLimitedBody = false

    /// No TrueDepth camera (or the Simulator): a made-up face is shown and sent instead.
    let isDemo = !CameraSource.isSupported

    private let engine: TrackingEngine
    private let storage = Storage.inApplicationSupport()
    private let cues = Cues()
    @ObservationIgnored private var body3D: Body3DSupport?
    @ObservationIgnored private var camera: CameraSource?
    @ObservationIgnored private var lifecycle: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false

    init() {
        let settings = storage.load("settings", over: Settings())
        let placements = storage.load(PlacementList.self, from: "placements") ?? PlacementList()
        let face = storage.load(FaceProfile.self, from: "face")
        self.settings = settings
        self.placements = placements
        self.face = face
        body3D = storage.load(Body3DSupport.self, from: "body3d")
        engine = TrackingEngine(settings: settings, calibration: placements.active.calibration, face: face)
        if !isDemo {
            camera = CameraSource(engine: engine) { [weak self] problem in
                Task { @MainActor in self?.cameraChanged(problem) }
            } onBody3D: { [weak self] works in
                Task { @MainActor in self?.learned(body3DWorks: works) }
            }
        }
        Task { [weak self, engine] in
            for await snapshot in engine.snapshots { self?.receive(snapshot) }
        }
        Task { [weak self, engine] in
            for await event in engine.events { self?.handle(event) }
        }
        Task { [weak self] in
            for await _ in NWPathMonitor() { self?.phoneAddresses = LocalAddress.all() }
        }
    }

    // MARK: Body tracking

    private var bodyIsLimited: Bool {
        #if targetEnvironment(simulator)
            // `-limitedBody YES`, for the UI tests.
            return UserDefaults.standard.bool(forKey: "limitedBody")
        #else
            return Body3DSupport.isLimited(body3D, model: Self.model, system: UIDevice.current.systemVersion)
        #endif
    }

    private func learned(body3DWorks works: Bool) {
        let new = Body3DSupport(works: works, system: UIDevice.current.systemVersion)
        // Seen working once is proof; not finding anybody may have another reason.
        guard new != body3D, works || body3D != Body3DSupport(works: true, system: new.system) else { return }
        // On a phone already known for it, turning it on has warned before.
        let isNews = !works && !bodyIsLimited
        body3D = new
        save(new, as: "body3d")
        if isNews && settings.tracksBody { warnsOfLimitedBody = true }
    }

    /// Such as `iPhone11,8`.
    private static let model: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    /// `-tooDark YES`, for the UI tests.
    private static var demoFace: SyntheticFace {
        var face = SyntheticFace()
        if UserDefaults.standard.bool(forKey: "tooDark") { face.light = CameraLight(iso: 1600, exposure: 1.0 / 61) }
        return face
    }

    // MARK: Lifecycle

    func resume() {
        // Closing Control Centre also makes the app active, without it having been suspended.
        guard !isRunning else { return }
        isRunning = true
        // The phone sits on a stand untouched for hours.
        UIApplication.shared.isIdleTimerDisabled = true
        phoneAddresses = LocalAddress.all()
        LocalAddress.askForAccess()
        inOrder { [engine, camera] in
            await engine.start()
            if let camera { camera.start() } else { await engine.startSyntheticFace(Self.demoFace) }
        }
    }

    func suspend() {
        guard isRunning else { return }
        isRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
        inOrder { [weak self, engine, camera] in
            camera?.stop()
            await engine.stop()
            self?.snapshot = nil
            self?.trail = []
        }
    }

    /// A quick switch away and back must not run its stop after its start.
    private func inOrder(_ work: @escaping @MainActor () async -> Void) {
        let previous = lifecycle
        lifecycle = Task {
            await previous?.value
            await work()
        }
    }

    // MARK: Calibration

    func calibrate(_ kind: CalibrationKind) {
        Task { [engine] in
            switch kind {
            case .position: await engine.startHeadCalibration()
            case .face: await engine.startFaceCalibration()
            }
        }
    }

    func cancelCalibration() {
        Task { [engine] in await engine.cancelCalibration() }
    }

    func dismissCalibration() {
        cues.end()
        calibration = nil
    }

    func dismissPhoneMoved() {
        Task { [engine] in await engine.dismissPhoneMoved() }
    }

    func forgetFace() {
        face = nil
        storage.remove("face")
        Task { [engine] in await engine.use(nil as FaceProfile?) }
    }

    // MARK: Placements

    func selectPlacement(_ name: String) { changePlacements { $0.select(name) } }
    func deletePlacement(_ name: String) { changePlacements { $0.delete(name) } }
    func addPlacement(_ name: String) throws { try changePlacements { try $0.add(name) } }
    func renamePlacement(_ name: String, to new: String) throws { try changePlacements { try $0.rename(name, to: new) } }

    private func changePlacements(_ change: (inout PlacementList) throws -> Void) rethrows {
        try change(&placements)
        save(placements, as: "placements")
        trail = []
        Task { [engine, calibration = placements.active.calibration] in await engine.use(calibration) }
    }

    // MARK: From the engine

    private func receive(_ s: EngineSnapshot) {
        snapshot = s
        cameraProblem = nil
        if s.faceFound { trail.append(TrailPoint(time: s.time, raw: s.rawOffset, corrected: s.correctedOffset)) }
        trail.removeAll { $0.time < s.time - Self.trailSeconds }
    }

    private func cameraChanged(_ problem: String?) {
        cameraProblem = problem
        if problem != nil {
            snapshot = nil
            trail = []
        }
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .headStep(let step): prompt(step.prompt, .position)
        case .faceStep(let step): prompt(step.prompt, .face)
        case .captured: cues.beep()
        case .cancelled: dismissCalibration()
        case .headFinished(.success(let capture)):
            placements.calibrateActive(capture.calibration, at: .now)
            save(placements, as: "placements")
            trail = []
            var text = "The phone is \(capture.calibration.whereabouts)."
            if settings.tracksBody {
                let shoulders = switch capture.calibration.body {
                case nil: "\n\nYour shoulders weren't in view, so they aren't calibrated."
                case let body? where body.shoulderShare == nil:
                    "\n\nYour shoulders are calibrated, but not how you lean. Next time, lean from the hips and keep the chair still."
                default: "\n\nYour shoulders and how you lean are calibrated too."
                }
                text += shoulders
            }
            finish(.succeeded(text))
        case .faceFinished(.success(let profile)):
            face = profile
            save(profile, as: "face")
            finish(.succeeded(profile.measured.eyesWide
                ? "Your relaxed face, closed eyes and wide eyes are measured."
                : "Your relaxed face and closed eyes are measured. Wide eyes keep the default range."))
        case .headFinished(.failure(let failure)), .faceFinished(.failure(let failure)):
            finish(.failed(failure.reason))
        }
    }

    private func prompt(_ text: String, _ kind: CalibrationKind) {
        if calibration?.kind != kind || calibration?.outcome != nil {
            calibration = Calibration(kind: kind)
            cues.begin()
        }
        if settings.speakPrompts { cues.say(text) }
    }

    private func finish(_ outcome: Calibration.Outcome) {
        calibration?.outcome = outcome
        if case .failed = outcome { cues.fail() }
        guard settings.speakPrompts else { return }
        switch outcome {
        case .succeeded: cues.say("Done.")
        case .failed(let reason): cues.say(reason)
        }
    }

    private func save(_ value: some Encodable, as name: String) {
        do {
            try storage.save(value, as: name)
            saveProblem = nil
        } catch {
            saveProblem = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

extension PhoneCalibration {
    /// "30° to your left and 12° below you"
    var whereabouts: String {
        let (left, above) = phoneDirection
        let side = abs(left) < 3 ? "straight ahead" : "\(Int(abs(left).rounded()))° to your \(left > 0 ? "left" : "right")"
        let height = abs(above) < 3 ? "at head height" : "\(Int(abs(above).rounded()))° \(above > 0 ? "above" : "below") you"
        return "\(side) and \(height)"
    }
}
