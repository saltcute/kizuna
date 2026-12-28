import KizunaCore
import SwiftUI

/// Fills the screen with one instruction, large enough to read from an arm's length away.
struct CalibrationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var height

    private var isLandscape: Bool { height == .compact }

    var body: some View {
        VStack(spacing: isLandscape ? 12 : 24) {
            if let calibration = model.calibration {
                Text(calibration.kind.title)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                switch calibration.outcome {
                case nil: running
                case .succeeded(let text): result("Calibrated", text, "checkmark.circle.fill", .green)
                case .failed(let text): result("Not calibrated", text, "xmark.circle.fill", .red)
                }
                Spacer(minLength: 0)
                let layout = isLandscape ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 24))
                layout { buttons(calibration) }
            }
        }
        .padding(isLandscape ? 12 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var running: some View {
        if let p = model.snapshot?.calibration {
            Text(p.prompt)
                .font(.system(size: isLandscape ? 34 : 40, weight: .bold))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
            ProgressView(value: p.progress)
                .scaleEffect(y: 2)
                .padding(.horizontal, 24)
            Label(
                p.isPaused ? "Your face isn't in view. Waiting." : "\(Int(p.timeRemaining.rounded(.up))) s",
                systemImage: p.isPaused ? "pause.circle" : "timer")
            .font(.title3)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(0..<p.stepCount, id: \.self) { i in
                    Circle()
                        .fill(i <= p.stepIndex ? Color.accentColor : Color(.systemGray4))
                        .frame(width: 8, height: 8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(p.stepIndex + 1) of \(p.stepCount)")
        }
    }

    @ViewBuilder private func result(_ title: String, _ text: String, _ icon: String, _ color: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: isLandscape ? 44 : 64))
            .foregroundStyle(color)
        Text(title)
            .font(.largeTitle.bold())
        Text(text)
            .font(.title3)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private func buttons(_ calibration: AppModel.Calibration) -> some View {
        switch calibration.outcome {
        case nil:
            wide("Cancel") { model.cancelCalibration() }
                .buttonStyle(.bordered)
        case .succeeded:
            wide("Done") { model.dismissCalibration() }
                .buttonStyle(.borderedProminent)
        case .failed:
            wide("Try again") { model.calibrate(calibration.kind) }
                .buttonStyle(.borderedProminent)
            wide("Close") { model.dismissCalibration() }
                .buttonStyle(.bordered)
        }
    }

    private func wide(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .controlSize(.large)
    }
}
