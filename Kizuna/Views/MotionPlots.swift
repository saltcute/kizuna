import KizunaCore
import SwiftUI

/// The last two seconds of head movement from above and from the side, as the phone sees it and
/// corrected. After a good calibration, leaning straight forward draws a vertical blue line.
struct MotionPlots: View {
    var trail: [AppModel.TrailPoint]

    @Environment(\.verticalSizeClass) private var height

    private static let raw = Color(light: 0xF47230, dark: 0xE76624)
    private static let corrected = Color.accentColor

    var body: some View {
        // Side by side in landscape, where square plots of the full width would be taller than the screen.
        let layout = height == .compact
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            HStack(spacing: 12) {
                // Looking down, monitor at the top: the user's left is on the left.
                plot("From above", ahead: "toward monitor ↑") { CGPoint(x: -$0.x, y: -$0.z) }
                plot("From your right side", ahead: "toward monitor →") { CGPoint(x: $0.z, y: -$0.y) }
            }
            // Doubles as the legend and as the exact values.
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("cm").gridColumnAlignment(.leading)
                    Text("Left")
                    Text("Up")
                    Text("Forward")
                }
                .foregroundStyle(.secondary)
                row("As the phone sees it", Self.raw, trail.last?.raw)
                if hasCorrection { row("Corrected", Self.corrected, trail.last?.corrected) }
            }
            .font(.footnote)
            .monospacedDigit()
        }
        .padding(.vertical, 4)
    }

    private var hasCorrection: Bool { trail.last?.corrected != nil }

    private func row(_ name: String, _ color: Color, _ v: Vec3?) -> some View {
        GridRow {
            HStack(spacing: 6) {
                Capsule().fill(color).frame(width: 14, height: 3)
                Text(name)
            }
            ForEach(Array([v?.x, v?.y, v?.z].enumerated()), id: \.offset) { _, value in
                Text(value.map(centimetres) ?? "–")
                    .frame(minWidth: 44, alignment: .trailing)
            }
        }
    }

    private func centimetres(_ metres: Double) -> String {
        // Adding zero turns -0 into 0.
        ((metres * 1000).rounded() / 10 + 0).formatted(.number.precision(.fractionLength(1)))
    }

    private func plot(_ title: String, ahead: String, project: @escaping (Vec3) -> CGPoint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.medium))
            Canvas { context, size in
                draw(in: context, size: size, project: project)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
            Text("\(ahead) · 10 cm grid")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func draw(in context: GraphicsContext, size: CGSize, project: (Vec3) -> CGPoint) {
        /// Metres from the middle to each edge.
        let reach = 0.2
        let scale = size.width / 2 / reach
        func point(_ v: Vec3) -> CGPoint {
            let p = project(v)
            return CGPoint(x: size.width / 2 + p.x * scale, y: size.height / 2 + p.y * scale)
        }

        for step in -1...1 {
            let at = size.width / 2 + Double(step) * 0.1 * scale
            var line = Path()
            line.move(to: CGPoint(x: at, y: 0))
            line.addLine(to: CGPoint(x: at, y: size.height))
            line.move(to: CGPoint(x: 0, y: at))
            line.addLine(to: CGPoint(x: size.width, y: at))
            context.stroke(line, with: .color(step == 0 ? Color(.systemGray3) : Color(.systemGray5)), lineWidth: 1)
        }

        func trace(_ points: [Vec3], _ color: Color) {
            guard let last = points.last else { return }
            var path = Path()
            path.addLines(points.map(point))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let end = point(last)
            let dot = CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(Color(.secondarySystemGroupedBackground)))
            context.fill(Path(ellipseIn: dot), with: .color(color))
        }
        trace(trail.map(\.raw), Self.raw)
        trace(trail.compactMap(\.corrected), Self.corrected)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
