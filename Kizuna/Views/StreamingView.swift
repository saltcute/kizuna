import SwiftUI

/// An empty screen for while the phone is only a camera. A tap hides everything else, another one
/// brings it back. Always black, which spares an OLED screen.
struct StreamingView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var hidesUI = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                Color.black
                // The light tab bar is hard to see on black. The dark one is fine.
                LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .center)
                    .frame(height: geometry.safeAreaInsets.bottom + 60)
                    .opacity(hidesUI || colorScheme == .dark ? 0 : 1)
            }
            .ignoresSafeArea()
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation { hidesUI.toggle() } }
        .accessibilityElement()
        .accessibilityLabel(hidesUI ? "Show controls" : "Hide controls")
        .accessibilityAddTraits(.isButton)
        .toolbar(hidesUI ? .hidden : .visible, for: .tabBar)
        // In light mode it would be black on black.
        .statusBarHidden()
        .persistentSystemOverlays(hidesUI ? .hidden : .automatic)
    }
}
