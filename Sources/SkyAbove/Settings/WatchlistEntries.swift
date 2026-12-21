import SwiftUI

struct WatchlistEntries: View {
    let model: AppModel
    let kind: TrafficSubscription.Kind
    let canFollow: Bool
    let follow: (TrafficSubscription) -> Void
    @Environment(\.appearsActive) private var appearsActive
    @State private var isEditing = false

    var body: some View {
        let items = model.savedSubscriptions(for: kind)
        let lastID = items.last?.id
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Saved on this Mac").font(.headline)
                Text(items.count, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                if !items.isEmpty {
                    Button {
                        isEditing.toggle()
                    } label: {
                        Text(isEditing ? "Done" : "Edit")
                            .fontWeight(isEditing ? .semibold : .regular)
                            .foregroundStyle(.tint)
                            .frame(minWidth: 44, minHeight: 28)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(minHeight: 28)
            if items.isEmpty {
                Text(kind == .flight ? "No aircraft on your watchlist yet." : "No satellites on your watchlist yet.")
                    .foregroundStyle(.secondary)
            } else {
                if kind == .flight {
                    Text("Follow sends exact call signs to adsb.fi. Regex matches only loaded flights.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            WatchlistRow(model: model, item: item, isEditing: isEditing, canFollow: canFollow) {
                                follow(item)
                            }
                            .overlay(alignment: .bottom) {
                                if item.id != lastID { Divider().padding(.leading, 28) }
                            }
                        }
                    }
                    .padding(.leading, SettingsLayout.groupInset)
                    .padding(.trailing, 6)
                    .background(.quinary, in: .rect(cornerRadius: SettingsLayout.groupRadius))
                }
                .accessibilityLabel(kind == .flight ? "Aircraft on your watchlist" : "Satellites on your watchlist")
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: items.count) { previous, current in
            if current == 0 || current > previous { isEditing = false }
        }
        .onChange(of: appearsActive) {
            if !appearsActive { isEditing = false }
        }
    }
}
