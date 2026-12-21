import SwiftUI

struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    var note: String?
    var hidesControlLabels = true
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .accessibilityHidden(true)
                Group {
                    if hidesControlLabels { control.labelsHidden() }
                    else { control }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(minHeight: 34)

            if let note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 28)
                    .padding(.bottom, 10)
            }
        }
    }
}
