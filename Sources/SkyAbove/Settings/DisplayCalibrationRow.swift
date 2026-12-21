import SwiftUI

struct DisplayCalibrationRow: View {
    @Binding var entry: DisplayCalibrationDraft.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(entry.number). \(entry.display.name)")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(Text(entry.display.name))
            HStack {
                if let size = entry.display.physicalSize {
                    let width = entry.format.format(Double(size.width))
                    let height = entry.format.format(Double(size.height))
                    Text("Automatic \(width) × \(height) mm")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Automatic size unavailable")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Use Automatic") { entry.restoreAutomatic() }
                    .settingsButton()
                    .disabled(entry.automatic)
                    .accessibilityLabel("Use automatic size for display \(entry.number)")
            }
            .font(.callout)
            HStack(spacing: 8) {
                Text("Width").accessibilityHidden(true)
                TextField("Width", text: $entry.width, prompt: Text("—"))
                    .accessibilityLabel("Display \(entry.number) width in millimeters")
                Text("Height").accessibilityHidden(true)
                TextField("Height", text: $entry.height, prompt: Text("—"))
                    .accessibilityLabel("Display \(entry.number) height in millimeters")
                Text("mm")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            if !entry.automatic && entry.manualSize == nil {
                Text("Enter 10–10,000 mm for each side. The longer side can be up to 8 times the shorter side.")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
