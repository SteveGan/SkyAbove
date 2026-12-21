import SwiftUI

struct DisplayCalibrationSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var draft = DisplayCalibrationDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Display sizes")
                .font(.headline)
            Text("Measure the visible area of each display in its current orientation. Exclude the bezel and enter sizes in millimeters.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach($draft.entries) { $entry in
                        if entry.number > 1 { Divider() }
                        DisplayCalibrationRow(entry: $entry)
                    }
                }
                .padding(4)
            }
            .frame(height: model.displays.count > 2 ? 260 : 220)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .settingsButton()
                Button("Apply", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .settingsButton(prominent: true)
                    .disabled(draft.sizes(for: model.displays) == nil)
            }
        }
        .padding(SettingsLayout.margin)
        .frame(width: 400)
        .onChange(of: model.displays, initial: true) {
            draft.refresh(model.displays, locale: locale) { model.calibratedSize(for: $0) }
        }
    }

    private func apply() {
        guard let sizes = draft.sizes(for: model.displays) else { return }
        model.setCalibratedSizes(sizes)
        dismiss()
    }
}
