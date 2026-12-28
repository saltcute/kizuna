import KizunaCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// Applied when editing ends: every change looks the name up and reopens the sockets.
    @State private var host = ""
    @FocusState private var focus: Field?
    @State private var asksToForgetFace = false

    private enum Field { case host, vmcPort, vtsPort, bodyRate }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                vtsSection($model.settings.vts)
                vmcSection($model.settings.vmc, $model.settings.bodyRate)
                Section {
                    Toggle("Mirror tracking", isOn: $model.settings.mirrorTracking)
                } footer: {
                    Text("The avatar moves like your reflection: raise your left arm and it raises its right one. The Track and Blendshapes tabs keep showing your real sides.")
                }
                Section {
                    VStack(alignment: .leading) {
                        LabeledContent("Smoothing", value: model.settings.smoothing == 0
                            ? "Off" : model.settings.smoothing.formatted(.percent.precision(.fractionLength(0))))
                        Slider(value: $model.settings.smoothing, in: 0...1, step: 0.1) { Text("Smoothing") }
                    }
                } footer: {
                    Text("Steadies the head and the eyes. Higher is calmer, but slow movements lag more.")
                }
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
                AddressRow(addresses: model.phoneAddresses, current: model.phoneAddress)
                portField("Port", vts.port, .vtsPort)
                Stepper(
                    "Position scale: \(vts.wrappedValue.positionScale.formatted(.number.precision(.fractionLength(1))))",
                    value: vts.positionScale, in: 0.1...5, step: 0.1)
            }
        } header: {
            Text("VTube Studio Compatible Output").textCase(nil)
        }
    }

    private func vmcSection(_ vmc: Binding<VMCSettings>, _ bodyRate: Binding<Int>) -> some View {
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
                    VStack(alignment: .leading) {
                        LabeledContent("Lean strength", value: vmc.wrappedValue.bodyLeanStrength.formatted(.number.precision(.fractionLength(1))))
                        Slider(value: vmc.bodyLeanStrength, in: 0.2...2, step: 0.1) { Text("Lean strength") }
                    }
                }
                VStack(alignment: .leading) {
                    LabeledContent("Move/Lean ratio", value: vmc.wrappedValue.bodyMove.formatted(.percent.precision(.fractionLength(0))))
                    Slider(value: vmc.bodyMove, in: 0...1, step: 0.1) { Text("Move/Lean ratio") }
                }
                Toggle("Send eye bones", isOn: vmc.eyeBones)
                Toggle("Track upper body", isOn: vmc.upperBody)
                if vmc.wrappedValue.upperBody {
                    Toggle("Track hands and fingers", isOn: vmc.hands)
                    BodyRateRow(rate: bodyRate, focus: $focus, field: .bodyRate)
                }
            }
        } header: {
            Text("VMC Output").textCase(nil)
        } footer: {
            if vmc.wrappedValue.enabled {
                Text("Upper body tracking is experimental and uses more battery.")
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
            Text("Position calibration").textCase(nil)
        } footer: {
            Text("If the avatar looks down as you lean toward the monitor, lower the pitch. About −2° is typical.")
        }
    }

    private func faceSection(_ calibration: Binding<CalibrationSettings>) -> some View {
        Section {
            Toggle("Use the face calibration", isOn: calibration.applyFaceProfile)
            Toggle("Measure wide-open eyes", isOn: calibration.measureEyesWide)
            if model.face != nil {
                Button("Delete face calibration", role: .destructive) { asksToForgetFace = true }
                    .confirmationDialog("Delete the face calibration?", isPresented: $asksToForgetFace, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { model.forgetFace() }
                    }
            }
        } header: {
            Text("Face calibration").textCase(nil)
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

/// The phone's address, to type into the PC app. Tapping it lists the others, if there are any.
private struct AddressRow: View {
    var addresses: [LocalAddress.Entry]
    var current: String?

    var body: some View {
        LabeledContent("IP address") {
            TextField("Not on Wi-Fi", text: .constant(current ?? ""))
                .multilineTextAlignment(.trailing)
                .disabled(true)
                .foregroundStyle(.secondary)
        }
        .overlay {
            if addresses.count > 1 || (current == nil && !addresses.isEmpty) {
                // On top, because a disabled field takes no taps.
                Menu {
                    // Buttons, because a menu greys out plain text.
                    ForEach(addresses, id: \.self) { entry in
                        Button("\(entry.network): \(entry.address)") { UIPasteboard.general.string = entry.address }
                    }
                } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .accessibilityLabel("Show all IP addresses")
            }
        }
    }
}

/// A slider for the usual rates, and a field for any other.
private struct BodyRateRow<Field: Hashable>: View {
    private static var stops: [Int] { [15, 30, 60] }

    @Binding var rate: Int
    var focus: FocusState<Field?>.Binding
    var field: Field
    /// Applied when editing ends, or typing "30" would pass through 3.
    @State private var typed = 0

    var body: some View {
        VStack(alignment: .leading) {
            Text("Body tracking rate")
            HStack {
                // The stops are evenly spaced, though the rates aren't.
                Slider(value: stop, in: 0...Double(Self.stops.count - 1), step: 1) {
                    Text("Body tracking rate")
                } minimumValueLabel: {
                    Text("15")
                } maximumValueLabel: {
                    Text("60")
                }
                .accessibilityValue("\(rate) fps")
                TextField("5–60", value: $typed, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .focused(focus, equals: field)
                    .frame(width: 60)
                    .accessibilityLabel("Body tracking frames per second")
                    .onSubmit(commit)
                Text("fps").foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .onAppear { typed = rate }
        .onDisappear(perform: commit)
        .onChange(of: rate) { typed = rate }
        .onChange(of: focus.wrappedValue) { old, new in
            if old == field { commit() }
            // So that typing replaces the number.
            if new == field {
                Task { UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil) }
            }
        }
    }

    private var stop: Binding<Double> {
        Binding {
            // The nearest stop, when another rate was typed.
            Double(Self.stops.indices.min { abs(Self.stops[$0] - rate) < abs(Self.stops[$1] - rate) } ?? 0)
        } set: {
            rate = Self.stops[Int($0.rounded())]
        }
    }

    private func commit() {
        guard typed != rate else { return }
        rate = min(max(typed, Settings.bodyRates.lowerBound), Settings.bodyRates.upperBound)
        typed = rate
    }
}

private struct FlipsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            section("VTube Studio Compatible Output", $model.settings.vts.flips, "The numbers here look right, but the avatar goes the wrong way.")
            section("VMC Output", $model.settings.vmc.flips, nil)
            section("Camera", $model.settings.inputFlips, "The movement plot itself goes the wrong way. Calibrate again after changing these.")
            Section {
                Toggle("Swap left and right arms", isOn: $model.settings.mirrorBody)
            } header: {
                Text("Upper body").textCase(nil)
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
            Text(title).textCase(nil)
        } footer: {
            if let footer { Text(footer) }
        }
    }
}
