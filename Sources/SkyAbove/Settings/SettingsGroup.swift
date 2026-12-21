import SwiftUI

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .toggleStyle(.switch)
        .pickerStyle(.segmented)
        .padding(.horizontal, SettingsLayout.groupInset)
        .padding(.vertical, 4)
        .background(.quinary, in: .rect(cornerRadius: SettingsLayout.groupRadius))
    }
}
