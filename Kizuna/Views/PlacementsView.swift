import KizunaCore
import SwiftUI

/// Saved phone positions. Switching applies at once, so moving the phone between known spots needs
/// no new calibration.
struct PlacementsView: View {
    @Environment(AppModel.self) private var model
    @State private var isNaming = false
    /// The placement being renamed; nil while adding one.
    @State private var renaming: String?
    @State private var name = ""
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(model.placements.placements) { placement in
                    row(placement)
                }
            } footer: {
                Text("Save one for each spot the phone stands in. Position calibration goes into the selected placement.")
            }
        }
        .navigationTitle("Placements")
        .toolbar {
            Button("Add", systemImage: "plus") { ask(renaming: nil) }
        }
        .alert(renaming == nil ? "New placement" : "Rename placement", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save", action: commit)
        }
        .alert("Can't save", isPresented: .constant(problem != nil)) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    private func row(_ placement: Placement) -> some View {
        Button {
            model.selectPlacement(placement.name)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(placement.name)
                        .foregroundStyle(Color.primary)
                    Text(placement.calibration.isCalibrated ? "Phone \(placement.calibration.whereabouts)" : "Not calibrated")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if placement.name == model.placements.activeName {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
        }
        .accessibilityAddTraits(placement.name == model.placements.activeName ? .isSelected : [])
        .swipeActions {
            Button("Delete", role: .destructive) { model.deletePlacement(placement.name) }
            Button("Rename") { ask(renaming: placement.name) }
        }
    }

    private func ask(renaming old: String?) {
        renaming = old
        name = old ?? ""
        isNaming = true
    }

    private func commit() {
        do {
            if let renaming { try model.renamePlacement(renaming, to: name) } else { try model.addPlacement(name) }
        } catch {
            problem = error.localizedDescription
        }
    }
}
