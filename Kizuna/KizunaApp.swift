import SwiftUI

@main
struct KizunaApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .onChange(of: phase, initial: true) {
            switch phase {
            case .active: model.resume()
            // Not on .inactive: that also happens behind permission questions and Control Centre.
            case .background: model.suspend()
            default: break
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView {
            TrackView()
                .tabItem { Label("Track", systemImage: "face.dashed") }
            ShapesView()
                .tabItem { Label("Blendshapes", systemImage: "slider.horizontal.3") }
            StreamingView()
                .tabItem { Label("Streaming", systemImage: "dot.radiowaves.left.and.right") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .fullScreenCover(isPresented: .constant(model.calibration != nil)) {
            CalibrationView()
                .environment(model)
        }
        .alert("Limited body tracking", isPresented: $model.warnsOfLimitedBody) {
            Button("Use anyway", role: .cancel) {}
            Button("Turn off") { model.settings.vmc.upperBody = false }
        } message: {
            Text("Apple's 3D body detection doesn't seem to work on this iPhone, so Kizuna estimates your arms from a flat picture. They will be less accurate, and the turn of your torso isn't tracked. Your face and fingers aren't affected.")
        }
    }
}
