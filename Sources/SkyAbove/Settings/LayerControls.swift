import SwiftUI

struct LayerControls: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "Flights", systemImage: "airplane", note: model.flightNote) {
                HStack(spacing: 12) {
                    if model.settings.wallpaperEnabled && model.settings.flights {
                        Text("\(model.flightCount) in view")
                            .foregroundStyle(.secondary).font(.callout).monospacedDigit()
                    }
                    Toggle("Show flights", isOn: $model.settings.flights)
                }
            }
            Divider()
            SettingsRow(title: "Satellites", systemImage: "antenna.radiowaves.left.and.right", note: model.satelliteNote) {
                HStack(spacing: 12) {
                    if model.settings.wallpaperEnabled && model.settings.satellites {
                        Text("\(model.satelliteCount) in view")
                            .foregroundStyle(.secondary).font(.callout).monospacedDigit()
                    }
                    Toggle("Show satellites", isOn: $model.settings.satellites)
                }
            }
            Divider()
            SettingsRow(title: "Watchlist", systemImage: "star") {
                Toggle("Watchlist", isOn: $model.settings.watchlistEnabled)
                    .accessibilityHint("Show or hide highlights for flights and satellites on your watchlist.")
            }
            .help("Show or hide watchlist highlights on all displays. Your saved entries stay in the list.")
            Divider()
            SettingsRow(title: "Hover labels", systemImage: "cursorarrow.rays") {
                Toggle("Hover labels", isOn: $model.settings.labels)
            }
            .help("Hover over a plane for flight details or a satellite for its name and path.")
        }
    }
}
