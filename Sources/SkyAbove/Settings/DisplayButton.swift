import SwiftUI

struct DisplayButton: View {
    let choice: DisplayChoice
    let frame: CGRect
    let spanning: Bool
    @Binding var selection: String

    var body: some View {
        let selected = selection == choice.id
        let shape = RoundedRectangle(cornerRadius: 5)
        let color = selected ? Color.accentColor : Color.secondary
        let hint: LocalizedStringKey = spanning ? "Center the shared map on this display." : "Edit this display’s map."
        Button {
            selection = choice.id
        } label: {
            Text(choice.number, format: .number)
                .font(.body.weight(selected ? .bold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: max(0, frame.width - 3), height: max(0, frame.height - 3))
                .clipped()
                .background(color.opacity(selected ? 0.2 : 0.1), in: shape)
                .overlay {
                    shape.strokeBorder(color, lineWidth: selected ? 2.5 : 1)
                }
                .frame(width: frame.width, height: frame.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Display \(choice.number), \(choice.name)")
        .accessibilityHint(hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(Text(choice.name))
        .position(x: frame.midX, y: frame.midY)
    }
}
