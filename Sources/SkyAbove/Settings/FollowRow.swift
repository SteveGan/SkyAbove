import SwiftUI

struct FollowRow: View {
    let model: AppModel
    let selected: Bool
    let editing: Bool
    let change: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Follow a Flight or Satellite")
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            if selected {
                if editing {
                    FollowPicker(model: model, cancel: cancel)
                } else if let target = model.followTarget {
                    HStack(alignment: .top) {
                        MapCenterRow(title: targetTitle(target), changeLabel: "Change flight or satellite", change: change)
                        Button("Stop", action: model.stopFollow)
                            .settingsButton()
                            .help("Stop following and return to your saved location.")
                    }
                    if model.followLost {
                        Text("Tracking paused. The map is at the last known position.")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
    }

    private func targetTitle(_ target: FollowTarget) -> String {
        let identifier = target.rawID.uppercased()
        let kind = target.kind == .aircraft ? "Flight" : "Satellite"
        return target.label == identifier ? "\(target.label) · \(kind)" : "\(target.label) · \(identifier)"
    }
}
