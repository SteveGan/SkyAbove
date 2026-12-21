import SwiftUI

struct Controls: View {
    let model: AppModel
    let updates: AppUpdates?
    @State private var managingWatchlist = false
    let save: () -> Void

    private var mapID: String? {
        model.displayMode == .span ? nil : model.selectedDisplayID
    }

    var body: some View {
        Group {
            if managingWatchlist {
                WatchlistManager(model: model, showing: $managingWatchlist)
            } else {
                GeometryReader { panel in
                    VStack(spacing: 0) {
                        MapHeader(model: model, updates: updates)
                            .frame(height: SettingsLayout.previewHeight(
                                in: panel.size.height, compact: !model.settings.hasChosenLocation
                            ))
                            .padding(.horizontal, SettingsLayout.margin)
                        ScrollView {
                            VStack(spacing: 10) {
                                if model.displays.count > 1 {
                                    DisplayControls(model: model)
                                }
                                MapCenterControls(model: model)
                                    .id(mapID)
                                MapControls(model: model)
                                LayerControls(model: model)
                                WatchlistButton(count: model.settings.subscriptions.count) {
                                    managingWatchlist = true
                                }
                                GeneralControls(model: model)
                            }
                            .padding(.horizontal, SettingsLayout.margin)
                            .padding(.vertical, 10)
                        }
                        Divider()
                        SettingsFooter(updates: updates, save: save)
                    }
                }
            }
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(model.isDark ? .dark : .light)
    }
}
