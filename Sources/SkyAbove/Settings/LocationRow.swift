import SwiftUI

struct LocationRow: View {
    let model: AppModel
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Use My Location").fixedSize()
                Spacer()
                if selected {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if model.locationNote != nil {
                        Button("Retry", action: model.requestLocation)
                            .settingsButton()
                    }
                }
            }
            .frame(minHeight: 36)
            if selected, let note = model.locationNote {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
        }
    }

    private var status: String {
        if !model.settings.wallpaperEnabled { return "Location paused" }
        if model.waitingForLocation { return "Locating…" }
        if model.hasLocationFix { return model.locationName }
        return "Showing \(model.locationName) for now"
    }
}
