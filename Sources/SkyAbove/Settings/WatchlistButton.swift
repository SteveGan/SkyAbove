import SwiftUI

struct WatchlistButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsGroup {
                SettingsRow(title: "Manage Watchlist", systemImage: "list.star") {
                    HStack(spacing: 8) {
                        Text("\(count) saved")
                            .monospacedDigit()
                        Image(systemName: "chevron.forward")
                            .fontWeight(.semibold)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Manage Watchlist")
        .accessibilityValue("\(count) saved")
        .help("Add or edit flight call signs and satellite names.")
    }
}
