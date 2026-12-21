import SwiftUI

struct DisplayControls: View {
    @Bindable var model: AppModel
    @State private var calibrating = false

    var body: some View {
        let choices = DisplayChoice.choices(for: model.displays, layout: model.spanLayout)
        let spanning = model.displayMode == .span
        let title: LocalizedStringKey = spanning ? "Center display" : "Editing display"
        SettingsGroup {
            SettingsRow(title: "Displays", systemImage: "display.2") {
                Picker("Display mode", selection: $model.displayMode) {
                    Text("Independent").tag(DisplayMode.independent)
                    Text("Span").tag(DisplayMode.span)
                }
                .help("Set a separate map for each display or extend one map across all displays.")
            }
            Divider()
            HStack(spacing: 16) {
                GeometryReader { area in
                    ForEach(choices) { choice in
                        DisplayButton(choice: choice, frame: choice.thumbnail(in: area.size),
                                      spanning: spanning, selection: $model.selectedDisplayID)
                    }
                }
                // The diagram always follows the physical left-to-right arrangement in macOS.
                .environment(\.layoutDirection, .leftToRight)
                .frame(minWidth: 72, maxWidth: 164)
                .frame(height: 64)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Picker(title, selection: $model.selectedDisplayID) {
                        ForEach(choices) { choice in
                            Text("\(choice.number). \(choice.name)").tag(choice.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
            if spanning {
                Divider()
                SettingsRow(title: "Display sizes", systemImage: "ruler") {
                    HStack(spacing: 10) {
                        Text(sizeStatus)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("Calibrate…") { calibrating = true }
                            .settingsButton()
                            .accessibilityLabel("Calibrate display sizes")
                    }
                }
            }
        }
        .sheet(isPresented: $calibrating) {
            DisplayCalibrationSheet(model: model)
        }
    }

    private var sizeStatus: LocalizedStringKey {
        if model.displays.contains(where: { $0.physicalSize == nil && model.calibratedSize(for: $0) == nil }) {
            return "Size missing"
        }
        return model.displays.contains { model.calibratedSize(for: $0) != nil } ? "Calibrated" : "Automatic"
    }
}
