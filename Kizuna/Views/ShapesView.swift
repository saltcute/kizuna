import KizunaCore
import SwiftUI

/// All 52 blendshapes, live.
struct ShapesView: View {
    @Environment(AppModel.self) private var model
    @State private var showsRaw = false

    private static let groups: [(name: String, shapes: [BlendShape])] = {
        let titles = [("eye", "Eyes"), ("brow", "Brows"), ("jaw", "Jaw"), ("mouth", "Mouth"), ("cheek", "Cheeks"),
            ("nose", "Nose"), ("tongue", "Tongue")]
        return titles.map { prefix, title in (title, BlendShape.allCases.filter { $0.rawValue.hasPrefix(prefix) }) }
    }()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Values", selection: $showsRaw) {
                        Text("Sent").tag(false)
                        Text("From ARKit").tag(true)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    if model.face == nil { Text("Both are the same until you calibrate your face.") }
                }
                if let s = model.snapshot {
                    let values = showsRaw ? s.rawShapes : s.shapes
                    ForEach(Self.groups, id: \.name) { group in
                        Section(group.name) {
                            ForEach(group.shapes, id: \.self) { ShapeRow(name: $0.rawValue, value: values[$0]) }
                        }
                    }
                }
            }
            .listRowSpacing(0)
            .environment(\.defaultMinListRowHeight, 32)
            .navigationTitle("Blendshapes")
            .overlay {
                if model.snapshot == nil {
                    ContentUnavailableView("Not tracking", systemImage: "face.dashed")
                }
            }
        }
    }
}

private struct ShapeRow: View {
    var name: String
    var value: Double

    var body: some View {
        HStack(spacing: 12) {
            Text(name)
                .font(.footnote)
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.accentColor.opacity(0.18))
                    Capsule().fill(Color.accentColor)
                        .frame(width: geometry.size.width * min(1, max(0, value)))
                }
            }
            .frame(height: 6)
            Text(value.formatted(.number.precision(.fractionLength(2))))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
    }
}
