import SwiftUI

struct GeneralControls: View {
    let model: AppModel

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "Launch at login", systemImage: "power", note: model.loginNote) {
                Toggle("Launch at login", isOn: Binding(get: { model.atLogin }, set: model.loginChanged))
            }
        }
    }
}
