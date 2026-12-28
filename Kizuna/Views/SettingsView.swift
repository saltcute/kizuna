import KizunaCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// Applied when editing ends: every change looks the name up and reopens the sockets.
    @State private var host = ""
    @FocusState private var focus: Field?
    @State private var asksToForgetFace = false

    private enum Field { case host, vmcPort, vtsPort }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                vtsSection($model.settings.vts)
                vmcSection($model.settings.vmc)
                positionSection($model.settings)
                faceSection($model.settings.calibration)
                Section {
                    NavigationLink("Fix a reversed direction") { FlipsView() }
                } footer: {
                    Text("If the avatar moves the wrong way on one axis.")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focus = nil }
                }
            }
            .onAppear { host = model.settings.vmc.host }
            .onChange(of: focus) { old, _ in
                if old == .host { commitHost() }
            }
        }
    }

    private func commitHost() {
        host = host.trimmingCharacters(in: .whitespaces)
        model.settings.vmc.host = host
    }

    private func vtsSection(_ vts: Binding<VTSSettings>) -> some View {
        Section {
            Toggle("Send VTube Studio protocol", isOn: vts.enabled)
            if vts.wrappedValue.enabled {
                portField("Port", vts.port, .vtsPort)
                Stepper(
                    "Position scale: \(vts.wrappedValue.positionScale.formatted(.number.precision(.fractionLength(1))))",
                    value: vts.positionScale, in: 0.1...5, step: 0.1)
            }
        } header: {
            Text("VTube Studio protocol")
        } footer: {
            Text("Works like the VTube Studio iPhone app for PC apps that can use it as a tracker, such as VNyan. Close VTube Studio on this phone first.")
        }
    }

    private func vmcSection(_ vmc: Binding<VMCSettings>) -> some View {
        Section {
            Toggle("Send VMC protocol", isOn: vmc.enabled)
            if vmc.wrappedValue.enabled {
                LabeledContent("PC address") {
                    TextField("192.168.1.10", text: $host)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .host)
                        .onSubmit(commitHost)
                }
                portField("Port", vmc.port, .vmcPort)
                Picker("Blendshape names", selection: vmc.naming) {
                    Text("EyeBlinkLeft").tag(VMCSettings.Naming.pascalCase)
                    Text("eyeBlinkLeft").tag(VMCSettings.Naming.camelCase)
                }
                Toggle("Lean the body", isOn: vmc.bodyLean)
                if vmc.wrappedValue.bodyLean {
                    LabeledContent("Lean strength") {
                        Slider(value: vmc.bodyLeanStrength, in: 0.2...2) { Text("Lean strength") }
                    }
                }
                Toggle("Send eye bones", isOn: vmc.eyeBones)
                Toggle("Track upper body", isOn: vmc.upperBody)
            }
        } header: {
            Text("VMC protocol")
        } footer: {
            if vmc.wrappedValue.enabled {
                Text("The names must match your model. Leaning needs a position calibration. Eye bones are for models whose eyes don't follow the eyeLook blendshapes.\n\nUpper body adds your arms and the turn of your torso, but not hands or fingers. It is experimental and uses more battery. Place the phone so that it sees your elbows; arms it can't see hang down.")
            }
        }
    }

    private func positionSection(_ settings: Binding<Settings>) -> some View {
        Section {
            Stepper(
                "Time to sit back: \(Int(settings.wrappedValue.calibration.startDelay)) s",
                value: settings.calibration.startDelay, in: 0...10, step: 1)
            Toggle("Measure how your head turns", isOn: settings.calibration.measureTurnAxis)
            Stepper(
                "Pitch per 10 cm of lean: \(settings.wrappedValue.calibration.leanPitchPer10cm.formatted(.number.precision(.fractionLength(1))))°",
                value: settings.calibration.leanPitchPer10cm, in: -10...10, step: 0.5)
            Toggle("Speak the instructions", isOn: settings.speakPrompts)
            Toggle("Close your eyes for 2 s to calibrate", isOn: settings.eyesClosedGesture)
        } header: {
            Text("Position calibration")
        } footer: {
            Text("If the avatar looks down as you lean toward the monitor, lower the pitch. About −2° is typical.")
        }
    }

    private func faceSection(_ calibration: Binding<CalibrationSettings>) -> some View {
        Section("Face calibration") {
            Toggle("Use the face calibration", isOn: calibration.applyFaceProfile)
            Toggle("Measure wide-open eyes", isOn: calibration.measureEyesWide)
            if model.face != nil {
                Button("Delete face calibration", role: .destructive) { asksToForgetFace = true }
                    .confirmationDialog("Delete the face calibration?", isPresented: $asksToForgetFace, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { model.forgetFace() }
                    }
            }
        }
    }

    private func portField(_ title: String, _ port: Binding<UInt16>, _ field: Field) -> some View {
        LabeledContent(title) {
            TextField(title, value: port, format: .number.grouping(.never))
                .multilineTextAlignment(.trailing)
                .keyboardType(.numberPad)
                .focused($focus, equals: field)
        }
    }
}

private struct FlipsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            section("VTube Studio protocol", $model.settings.vts.flips, "The numbers here look right, but the avatar goes the wrong way.")
            section("VMC protocol", $model.settings.vmc.flips, nil)
            section("Camera", $model.settings.inputFlips, "The movement plot itself goes the wrong way. Calibrate again after changing these.")
            Section {
                Toggle("Swap left and right arms", isOn: $model.settings.mirrorBody)
            } header: {
                Text("Upper body")
            } footer: {
                Text("If the avatar raises the wrong arm.")
            }
        }
        .navigationTitle("Reversed directions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ flips: Binding<AxisFlips>, _ footer: String?) -> some View {
        Section {
            Toggle("Turn left / right", isOn: flips.yaw)
            Toggle("Look up / down", isOn: flips.pitch)
            Toggle("Tilt left / right", isOn: flips.roll)
            Toggle("Lean left / right", isOn: flips.posX)
            Toggle("Rise / sink", isOn: flips.posY)
            Toggle("Lean forward / back", isOn: flips.posZ)
        } header: {
            Text(title)
        } footer: {
            if let footer { Text(footer) }
        }
    }
}
