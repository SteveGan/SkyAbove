import SwiftUI

struct MapHeader: View {
    let model: AppModel
    let updates: AppUpdates?
    private var enabled: Bool { model.settings.wallpaperEnabled }

    var body: some View {
        Color(red: 0.035, green: 0.095, blue: 0.15)
            .overlay {
                PreviewOverlay(model: model).allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay {
                LinearGradient(colors: [.black.opacity(0.20), .black.opacity(0.04), .black.opacity(0.78)],
                               startPoint: .top, endPoint: .bottom)
                    .contentShape(.rect)
                    .onTapGesture { point in model.followPreview(at: point) }
                    .help("Click a flight or satellite to follow it.")
            }
            .overlay(alignment: .topTrailing) {
                let appleMap = model.previewMap?.style.isAbstract == false
                if appleMap || (model.loadingMap && !model.settings.mapStyle.isAbstract) {
                    HStack(spacing: 6) {
                        if model.loadingMap {
                            ProgressView().controlSize(.mini)
                        }
                        if appleMap {
                            Link("Apple Maps · Legal", destination: URL(string: "https://gspe21-ssl.ls.apple.com/html/attribution.html")!)
                                .buttonStyle(.plain)
                        } else {
                            Text("Loading map…")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .mapAttributionStyle()
                    .padding(.top, 8)
                    .padding(.trailing, SettingsLayout.groupInset)
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 8) {
                    Text("SkyAbove")
                        .font(.largeTitle.weight(.semibold))
                        .tracking(-0.8)
                        .contextMenu {
                            if let updates { UpdateMenu(updates: updates) }
                        }
                        .help("Right-click for version and update settings.")
                    Spacer()
                    Button(enabled ? "Turn Off Wallpaper" : "Turn On Wallpaper", systemImage: "power") {
                        model.settings.wallpaperEnabled.toggle()
                    }
                    .controlSize(.large)
                    .settingsButton()
                    .buttonBorderShape(.capsule)
                }
                .padding(.horizontal, SettingsLayout.groupInset)
                .padding(.bottom, model.settings.hasChosenLocation ? 16 : 8)
            }
            .clipShape(.rect(cornerRadius: SettingsLayout.groupRadius))
            // The preview's gradient stays dark behind the title and buttons.
            .environment(\.colorScheme, .dark)
    }
}

private extension View {
    @ViewBuilder
    func mapAttributionStyle() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(.black.opacity(0.22)), in: .capsule)
        } else {
            background(.black.opacity(0.65), in: .capsule)
        }
    }
}
