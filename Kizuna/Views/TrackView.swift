import KizunaCore
import SwiftUI

struct TrackView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                statusSection
                outputSection
                calibrationSection
                if !model.trail.isEmpty {
                    Section("Head movement") { MotionPlots(trail: model.trail) }
                }
            }
            .navigationTitle("Kizuna")
        }
    }

    // MARK: Status

    @ViewBuilder private var statusSection: some View {
        Section {
            if let problem = model.cameraProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            } else if let s = model.snapshot {
                HStack {
                    Label {
                        Text(s.faceFound ? "Tracking your face" : "No face in view")
                    } icon: {
                        Image(systemName: s.faceFound ? "checkmark.circle.fill" : "questionmark.circle")
                            .foregroundStyle(s.faceFound ? .green : .secondary)
                    }
                    Spacer()
                    Text("\(Int(s.framesPerSecond)) fps")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if let body = s.body {
                    BodyRow(part: "arm", left: body.leftArm, right: body.rightArm, rate: body.detectionsPerSecond)
                    if let left = body.leftHand, let right = body.rightHand {
                        BodyRow(part: "hand", left: left, right: right, rate: nil)
                    }
                }
            } else {
                Label("Starting the camera…", systemImage: "camera")
                    .foregroundStyle(.secondary)
            }
            if model.snapshot?.phoneMayHaveMoved == true {
                VStack(alignment: .leading, spacing: 8) {
                    Label("The phone may have moved since it was calibrated.", systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                    HStack {
                        Button("Calibrate") { model.calibrate(.position) }
                            .buttonStyle(.borderedProminent)
                        Button("Ignore") { model.dismissPhoneMoved() }
                            .buttonStyle(.bordered)
                    }
                }
            }
            if let light = model.snapshot?.lowLight { LowLightRow(light: light) }
            if let problem = model.saveProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            }
        } footer: {
            if model.isDemo {
                Text("Demo: this device can't track faces, so a made-up face is used.")
            }
        }
    }

    // MARK: Outputs

    private var outputSection: some View {
        Section("Send to PC") {
            if model.settings.vts.enabled {
                OutputRow(name: "VTube Studio Compatible Output", status: model.snapshot?.vts, waiting: vtsHint)
            }
            if model.settings.vmc.enabled {
                OutputRow(name: "VMC Output", status: model.snapshot?.vmc, waiting: "Starting…")
            }
            if !model.settings.vts.enabled && !model.settings.vmc.enabled {
                Text("Both outputs are off. Turn one on in Settings.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var vtsHint: String {
        guard let address = model.phoneAddress else { return "Connect the phone to Wi-Fi." }
        let port = model.settings.vts.port == VTS.defaultPort ? "" : ", port \(model.settings.vts.port)"
        return "Waiting. In the PC app, choose VTube Studio and enter phone IP \(address)\(port)."
    }

    // MARK: Calibration

    private var calibrationSection: some View {
        Section("Calibration") {
            CalibrateRow(
                title: "Position",
                detail: model.placements.active.calibratedAt.map {
                    "Phone \(model.placements.active.calibration.whereabouts), \($0.formatted(.relative(presentation: .named)))"
                } ?? "Not calibrated. Needed if the phone isn't straight in front of you.",
                action: { model.calibrate(.position) })
            CalibrateRow(
                title: "Face",
                detail: model.face.map { "Measured \($0.createdAt.formatted(.relative(presentation: .named)))" }
                    ?? "Not calibrated. Makes your relaxed face 0 and closed eyes 1.",
                action: { model.calibrate(.face) })
            NavigationLink {
                PlacementsView()
            } label: {
                LabeledContent("Phone placement", value: model.placements.activeName)
            }
        }
        .disabled(model.snapshot == nil)
    }
}

private struct LowLightRow: View {
    var light: CameraLight

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your environment could be too dark for steady tracking.")
                Group {
                    // Verbatim, because ISO is written without a thousands separator.
                    Text(verbatim: "ISO: \(Int(light.iso)) (target: \(Int(LowLightDetector.targetISO)) or lower)")
                    if light.exposure > 0 { Text("Exposure: 1/\(Int((1 / light.exposure).rounded())) s") }
                }
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        }
    }
}

private struct BodyRow: View {
    var part: String
    var left: Bool
    var right: Bool
    var rate: Double?

    var body: some View {
        HStack {
            Label {
                Text(text)
            } icon: {
                Image(systemName: left || right ? "checkmark.circle.fill" : "questionmark.circle")
                    .foregroundStyle(left || right ? .green : .secondary)
            }
            Spacer()
            if let rate {
                Text("\(Int(rate)) fps")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var text: String {
        switch (left, right) {
        case (true, true): "Tracking both \(part)s"
        case (true, false): "Tracking your left \(part)"
        case (false, true): "Tracking your right \(part)"
        case (false, false): "No \(part)s in view"
        }
    }
}

private struct OutputRow: View {
    var name: String
    var status: OutputStatus?
    var waiting: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } icon: {
            if status?.error != nil {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            } else if isSending {
                Image(systemName: "dot.radiowaves.right").foregroundStyle(.green)
            } else {
                Image(systemName: "hourglass").foregroundStyle(.secondary)
            }
        }
    }

    private var isSending: Bool { status?.destinations.isEmpty == false }

    private var detail: String {
        if let error = status?.error { return error }
        guard let to = status?.destinations, !to.isEmpty else { return waiting }
        return "Sending to \(to.joined(separator: ", "))"
    }
}

private struct CalibrateRow: View {
    var title: String
    var detail: String
    var action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Calibrate", action: action)
                .buttonStyle(.bordered)
                .accessibilityLabel("Calibrate \(title.lowercased())")
        }
    }
}
