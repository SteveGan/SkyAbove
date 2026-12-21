import SwiftUI

struct MapControls: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "Style", systemImage: "paintpalette", hidesControlLabels: false) {
                HStack(spacing: 16) {
                    if model.settings.mapStyle == .satellite {
                        Toggle("Show city names", isOn: $model.settings.placeNames)
                            .toggleStyle(.checkbox)
                    }
                    Picker("Style", selection: $model.settings.mapStyle) {
                        Text("Explore").tag(BasemapStyle.explore)
                        Text("Satellite").tag(BasemapStyle.satellite)
                        Divider()
                        Text("Christmas").tag(BasemapStyle.christmas)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .help("Explore and Satellite use Apple Maps. Christmas shows live traffic without a map.")
                }
            }
            Divider()
            SettingsRow(title: "Theme", systemImage: "circle.lefthalf.filled") {
                Picker("Theme", selection: $model.settings.appearance) {
                    Text("Light").tag(AppearanceMode.light)
                    Text("Dark").tag(AppearanceMode.dark)
                    Text("System").tag(AppearanceMode.system)
                }
                .pickerStyle(.menu)
                .help("Applies to maps and settings. Christmas keeps its own colors.")
            }
            Divider()
            SettingsRow(title: "Units", systemImage: "ruler") {
                Picker("Units", selection: $model.settings.units) {
                    Text("Metric").tag(DisplayUnits.metric)
                    Text("Imperial").tag(DisplayUnits.imperial)
                }
                .pickerStyle(.menu)
                .help("Applies to map range, aircraft altitude and ground speed.")
            }
            Divider()
            SettingsRow(title: "Range", systemImage: "arrow.left.and.right") {
                let range = model.settings.units.widthLabel(kilometers: Int(model.mapWidth.rounded()))
                HStack(spacing: 12) {
                    Slider(value: $model.mapWidth, in: Preferences.widthRange,
                           onEditingChanged: model.editMapWidth) {
                        Text("Map range")
                    }
                    .accessibilityValue(range)
                    .help(model.displayMode == .span && model.displays.count > 1
                          ? "Range sets the longer edge of the center display. Other displays use the same scale."
                          : "Range sets the longer edge of this display.")
                    Text(range)
                        .monospacedDigit()
                        .frame(minWidth: 68, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: 240)
            }
            if let error = model.mapError {
                HStack(spacing: 12) {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.canRetryImagery {
                        Spacer()
                        Button("Retry", action: model.retryImagery)
                            .settingsButton()
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }
}
