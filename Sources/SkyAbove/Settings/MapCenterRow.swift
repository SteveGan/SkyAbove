import SwiftUI

/// Details of the selected fixed location or moving target.
struct MapCenterRow: View {
    let title: String
    let changeLabel: LocalizedStringKey
    let change: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(title)
            Spacer(minLength: 8)
            Button("Change…", action: change)
                .settingsButton()
                .accessibilityLabel(changeLabel)
                .accessibilityValue(title)
                .fixedSize()
        }
        .padding(.bottom, 8)
    }
}
