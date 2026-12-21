import SwiftUI

struct MapCenterControls: View {
    let model: AppModel
    // Search is provisional. Cancel reveals the still-active map, even if a
    // location fix or a new camera sample arrived while the field was open.
    @State private var editing: MapCenterMode?

    private var selection: MapCenterMode { editing ?? model.mapCenterMode }
    private var enabled: Bool { model.settings.wallpaperEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Map Center")
                .font(.headline)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            SettingsGroup {
                Picker("Map Center", selection: Binding(get: { selection }, set: select)) {
                    LocationRow(model: model, selected: selection == .current)
                        .disabled(!enabled)
                        .opacity(enabled ? 1 : 0.5)
                        .overlay(alignment: .bottom) { Divider().offset(y: 3) }
                        .tag(MapCenterMode.current)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Use a Fixed Location")
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        if selection == .fixed {
                            if editing == .fixed {
                                LocationPicker(model: model, done: cancel)
                            } else {
                                MapCenterRow(title: fixedTitle, changeLabel: "Change fixed location") {
                                    editing = .fixed
                                }
                            }
                        }
                    }
                    .overlay(alignment: .bottom) { Divider().offset(y: 3) }
                    .tag(MapCenterMode.fixed)
                    FollowRow(model: model, selected: selection == .follow, editing: editing == .follow,
                              change: { editing = .follow }, cancel: cancel)
                        .disabled(!enabled)
                        .opacity(enabled ? 1 : 0.5)
                        .tag(MapCenterMode.follow)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .buttonBorderShape(.capsule)
            }
            if !model.settings.hasChosenLocation || editing == .fixed || model.locationNote != nil {
                LocationDisclosure()
                    .font(.callout)
                    .padding(.horizontal, 4)
            }
        }
        .onChange(of: model.followSessionID) {
            // A preview click can start a session even for the same object.
            if model.followTarget != nil { cancel() }
        }
        .onChange(of: model.settings.wallpaperEnabled) {
            if !model.settings.wallpaperEnabled && editing == .follow { cancel() }
        }
    }

    private var fixedTitle: String {
        let name = model.settings.cityName
        return model.settings.hasChosenLocation ? name : "\(name) · Preview"
    }

    private func select(_ mode: MapCenterMode) {
        // Disabling a picker label alone doesn't disable its radio button.
        guard enabled || mode == .fixed || mode == model.mapCenterMode else { return }
        if mode == model.mapCenterMode {
            cancel()
        } else if mode == .current {
            cancel()
            model.requestLocation()
        } else {
            editing = mode
        }
    }

    private func cancel() { editing = nil }
}
