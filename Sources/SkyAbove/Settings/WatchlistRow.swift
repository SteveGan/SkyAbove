import SwiftUI

struct WatchlistRow: View {
    let model: AppModel
    let item: TrafficSubscription
    let isEditing: Bool
    let canFollow: Bool
    let follow: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind == .flight ? "airplane" : "antenna.radiowaves.left.and.right")
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityLabel(item.kind == .flight ? "Aircraft" : "Satellite")
            Text(item.value)
                .monospaced(item.isRegex)
                .foregroundStyle(item.isHidden ? .secondary : .primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(item.value)
            if item.isRegex {
                Text("Regex")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quinary, in: .capsule)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if isEditing {
                Button {
                    model.removeSubscription(item)
                } label: {
                    Label("Delete \(item.value)", systemImage: "minus.circle.fill")
                        .foregroundStyle(.red)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .help("Delete \(item.value)")
            } else {
                Button(action: follow) {
                    Text("Follow")
                        .foregroundStyle(.tint)
                        .frame(minWidth: 44, minHeight: 32)
                        .fixedSize()
                        .contentShape(.rect)
                }
                .accessibilityLabel("Follow \(item.value)")
                .disabled(!canFollow)
                Button {
                    model.toggleSubscriptionVisibility(item)
                } label: {
                    Label(visibilityAction, systemImage: item.isHidden ? "eye.slash" : "eye")
                        .foregroundStyle(item.isHidden ? Color.secondary : Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .help(visibilityAction)
            }
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .imageScale(.large)
    }

    private var visibilityAction: LocalizedStringKey {
        item.isHidden ? "Show highlight for \(item.value)" : "Hide highlight for \(item.value)"
    }
}
