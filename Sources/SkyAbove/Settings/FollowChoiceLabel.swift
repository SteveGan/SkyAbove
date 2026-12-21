import SwiftUI

struct FollowChoiceLabel: View {
    let target: FollowTarget
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        let aircraft = target.kind == .aircraft
        let identifier = target.rawID.uppercased()
        HStack(spacing: 8) {
            Image(systemName: aircraft ? "airplane" : "antenna.radiowaves.left.and.right")
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityLabel(aircraft ? "Flight" : "Satellite")
            Text(target.label)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if identifier != target.label {
                Text(identifier)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "checkmark")
                .foregroundStyle(.tint)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 32)
        .padding(.horizontal, 6)
        .background {
            if hovering { RoundedRectangle(cornerRadius: 6).fill(.quaternary) }
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("Follow \(target.label)")
    }
}
