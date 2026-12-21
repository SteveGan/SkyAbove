import SwiftUI

struct WatchlistManager: View {
    let model: AppModel
    @Binding var showing: Bool
    @State private var kind = TrafficSubscription.Kind.flight
    @State private var input = ""
    @State private var isRegex = false
    @State private var selection: TrafficSubscription?
    @FocusState private var editing: Bool

    var body: some View {
        let candidate = model.subscription(for: kind, value: input, isRegex: isRegex)
        let duplicate = candidate.flatMap(model.savedSubscription(matching:))
        let display = model.selectedDisplayID
        let mode = model.displayMode
        let canFollow = model.settings.wallpaperEnabled &&
            (kind == .flight ? model.settings.flights : model.settings.satellites)
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .leading) {
                Text("Watchlist")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                Button("Back", systemImage: "chevron.left", action: back)
                    .settingsButton()
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
            }
            Text(description)
                .foregroundStyle(.secondary)
            Picker("Watchlist category", selection: $kind) {
                Text("Aircraft").tag(TrafficSubscription.Kind.flight)
                Text("Satellites").tag(TrafficSubscription.Kind.satellite)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .onChange(of: kind) {
                selection = nil
                input = ""
                editing = true
            }

            if let item = selection {
                WatchlistFollowPicker(model: model, item: item) { match in
                    // A single exact match can return after the user has left this screen.
                    guard showing, selection == item, kind == item.kind, model.panelVisible,
                          display == model.selectedDisplayID, mode == model.displayMode else { return }
                    try model.followCandidate(match)
                    showing = false
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        TextField(placeholder, text: $input)
                            .textFieldStyle(.roundedBorder)
                            .monospaced(isRegex)
                            .autocorrectionDisabled()
                            .focused($editing)
                            .onSubmit { add(candidate) }
                        Toggle("Regex", isOn: $isRegex)
                            .toggleStyle(.checkbox)
                            .help("Match a regular expression, ignoring case.")
                            .onChange(of: isRegex) { editing = true }
                        Button("Add") { add(candidate) }
                            .settingsButton(prominent: true)
                            .disabled(candidate == nil || duplicate != nil)
                    }
                    .controlSize(.large)
                    Text(hint(for: candidate, duplicate: duplicate))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WatchlistEntries(model: model, kind: kind, canFollow: canFollow) { selection = $0 }
                    .id(kind)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SettingsLayout.margin)
        .padding(.bottom, SettingsLayout.margin)
        .onAppear { editing = true }
        .onChange(of: model.panelVisible) { if !model.panelVisible { selection = nil } }
        .onChange(of: display) { selection = nil }
        .onChange(of: mode) { selection = nil }
        .onChange(of: canFollow) { if !canFollow { selection = nil } }
    }

    private func back() {
        if selection != nil {
            selection = nil
            editing = true
        } else {
            showing = false
        }
    }

    private var description: LocalizedStringKey {
        if !model.settings.wallpaperEnabled {
            return "Turn on the wallpaper to follow objects and see watchlist highlights."
        }
        if kind == .flight && !model.settings.flights {
            return "Turn on Flights in settings to follow or highlight aircraft."
        }
        if kind == .satellite && !model.settings.satellites {
            return "Turn on Satellites in settings to follow or highlight satellites."
        }
        if let selection {
            if kind == .satellite { return "Matches come from the satellite catalog on this Mac." }
            return selection.isRegex
                ? "Only flights already loaded on this Mac are included."
                : "SkyAbove checks adsb.fi for this call sign worldwide."
        }
        if !model.settings.watchlistEnabled {
            return "Turn on Watchlist in settings to see highlights on the map."
        }
        return "Click the eye to show or hide a highlight on the map."
    }

    private var placeholder: LocalizedStringKey {
        if isRegex { return "Regular expression" }
        return kind == .flight ? "Flight call sign" : "Satellite name"
    }

    private func hint(for candidate: TrafficSubscription?, duplicate: TrafficSubscription?) -> LocalizedStringKey {
        if let duplicate {
            return duplicate.isHidden
                ? "Already on your watchlist. Click the crossed-out eye to enable this highlight."
                : "Already on your watchlist."
        }
        if !input.isEmpty && candidate == nil {
            if isRegex { return "Invalid regular expression. Check the pattern and try again." }
            return kind == .flight ? "Use 2 to 8 letters or digits." : "Enter a full satellite name, such as ISS or STARLINK-1234."
        }
        if isRegex {
            return kind == .flight
                ? "Match call signs, ignoring case. Try `^UAL\\d+$`."
                : "Match satellite names, ignoring case. Try `^STARLINK-`."
        }
        return kind == .flight
            ? "Use the ICAO call sign shown on the map, such as ASA123, UAL456 or DAL789."
            : "Use the full name shown on the map. All satellites with that name are highlighted."
    }

    private func add(_ item: TrafficSubscription?) {
        guard let item, model.savedSubscription(matching: item) == nil else { return }
        model.addSubscription(item)
        input = ""
        editing = true
    }
}
