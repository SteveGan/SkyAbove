import SwiftUI

struct FollowResults: View {
    let model: AppModel
    let term: String
    let kind: Marker.Kind?
    @Binding var submittedTerm: String?
    @Binding var field: FlightLookup.Kind?
    @State private var request: FlightLookup?
    @State private var remote: [FollowCandidate]?
    @State private var flightError: String?
    @State private var catalog: [FollowCandidate]?
    @State private var catalogError: String?
    @State private var selectionError: String?
    @State private var pendingReturn = false
    @State private var limit = 50

    private var showFlights: Bool { kind != .satellite && model.settings.flights }
    private var showSatellites: Bool { kind != .aircraft && model.settings.satellites }
    private var searchCatalog: Bool { showSatellites && !term.isEmpty && model.followSearch.online }
    private var flightField: FlightLookup.Kind { field ?? FlightLookup.suggestedKind(for: term) }
    private var lookup: FlightLookup? {
        guard showFlights, !term.isEmpty else { return nil }
        return FlightLookup(term, kind: flightField)
    }

    private var exactSatellites: ArraySlice<FollowCandidate> {
        let key = TrafficSubscription.satelliteKey(term)
        return (catalog ?? []).prefix { item in
            let target = item.target
            return target.rawID == key || "NORAD " + target.rawID == key ||
                TrafficSubscription.satelliteKey(target.label) == key
        }
    }

    private var showWorldwideSearch: Bool {
        guard showFlights, !term.isEmpty else { return false }
        if kind == .aircraft || request != nil || remote != nil || flightError != nil { return true }
        // In All, an exact satellite name/number already has a local answer.
        // The Flights tab still allows the same text as an aircraft identifier.
        return exactSatellites.isEmpty && (lookup != nil || catalog?.isEmpty != false)
    }

    var body: some View {
        let search = model.followSearch
        let visible = model.followChoices.filter { target in
            (kind == nil || target.kind == kind) && (term.isEmpty ||
                target.label.localizedStandardContains(term) || target.rawID.localizedStandardContains(term))
        }
        let known = Set(visible.map(\.id))
        let worldwide = (remote ?? []).filter { !known.contains($0.id) }
        let listed = known.union(worldwide.map(\.id))
        let local = showFlights ? search.cachedFlights(term).filter { !listed.contains($0.id) } : []
        let satellites = Array((catalog ?? []).lazy.filter { !known.contains($0.id) }.prefix(limit + 1))
        let rows = visible.count + local.count + worldwide.count + satellites.count
        VStack(alignment: .leading, spacing: 6) {
            if !search.online {
                note("Connect to the internet to follow an object.")
            } else if !showFlights && !showSatellites {
                note(kind == .aircraft ? "Turn on Flights to search for aircraft." :
                     kind == .satellite ? "Turn on Satellites to search the catalog." : "Turn on Flights or Satellites.")
            } else {
                if showWorldwideSearch { worldwideSearch }
                if searchCatalog && catalog == nil && catalogError == nil {
                    note("Searching satellite catalog…")
                }
                if let catalogError { note(catalogError) }
                if let selectionError { note(selectionError) }
                if rows > 0 {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            group("In view", items: visible.map(FollowCandidate.visible))
                            group("Worldwide flights", items: worldwide)
                            group("Nearby flights", items: local)
                            group("Satellite catalog", items: Array(satellites.prefix(limit)))
                            if satellites.count > limit {
                                Button("Show more satellites") { limit += 50 }
                                    .buttonStyle(.link)
                                    .padding(.vertical, 6)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(176, CGFloat(rows) * 32 + 22 * CGFloat(
                        [visible.isEmpty, local.isEmpty, worldwide.isEmpty, satellites.isEmpty].count { !$0 })))
                } else if term.isEmpty {
                    note("Nothing in view. Search for a flight or satellite anywhere.")
                } else if !showFlights && catalog?.isEmpty == true {
                    note("No matching satellites in the current catalog.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            guard searchCatalog else { return }
            do {
                try await Task.sleep(for: .milliseconds(220))
                let results = try await model.followSearch.satellites(term)
                try Task.checkCancellation()
                catalog = results
                if pendingReturn {
                    pendingReturn = false
                    handleReturn()
                }
            } catch {
                if !Task.isCancelled { catalogError = error.localizedDescription }
            }
        }
        .task(id: request) {
            guard let request else { return }
            do {
                let results = try await model.followSearch.worldwide(request)
                try Task.checkCancellation()
                remote = results
            } catch {
                if !Task.isCancelled { flightError = error.localizedDescription }
            }
            if !Task.isCancelled { self.request = nil }
        }
        .onChange(of: submittedTerm, initial: true) {
            guard let submittedTerm else { return }
            self.submittedTerm = nil
            guard submittedTerm == term else { return }
            if term.isEmpty {
                if let first = visible.first { choose(.visible(first)) }
            } else if searchCatalog && catalog == nil && catalogError == nil {
                // A quick Return on “ISS” or a NORAD ID must not send the
                // satellite query to the aircraft provider during debounce.
                pendingReturn = true
            } else {
                handleReturn()
            }
        }
    }

    private func handleReturn() {
        guard model.panelVisible else { return }
        let exact = exactSatellites
        if let satellite = exact.first {
            if exact.count == 1 { choose(satellite) }
        } else if let lookup, catalogError == nil {
            submit(lookup)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func group(_ name: LocalizedStringKey, items: [FollowCandidate]) -> some View {
        if !items.isEmpty {
            Text(name)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minHeight: 22)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { candidate in
                Button { choose(candidate) } label: {
                    FollowChoiceLabel(target: candidate.target, selected: model.followTarget?.id == candidate.id)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var worldwideSearch: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button("Search worldwide", systemImage: "globe") {
                    if let lookup { submit(lookup) }
                }
                .settingsButton()
                .disabled(lookup == nil || request != nil)
                Spacer(minLength: 2)
                Menu {
                    ForEach(FlightLookup.Kind.allCases, id: \.self) { type in
                        Button {
                            field = type
                            pendingReturn = false
                            request = nil
                            remote = nil
                            flightError = nil
                        } label: {
                            if type == flightField { Label(type.title, systemImage: "checkmark") }
                            else { Text(type.title) }
                        }
                    }
                } label: { Text(flightField.title) }
                .fixedSize()
                .accessibilityLabel("Aircraft identifier")
                .accessibilityValue(flightField.title)
            }
            if request != nil {
                note("Searching adsb.fi…")
            } else if let flightError {
                note(flightError)
            } else if remote?.isEmpty == true {
                note("No current airborne position found. Check the identifier or try again later.")
            } else if lookup == nil {
                note(flightField.hint)
            } else {
                note("Worldwide search sends the aircraft identifier to adsb.fi.")
            }
        }
    }

    private func submit(_ lookup: FlightLookup) {
        guard request == nil, model.followSearch.online else { return }
        pendingReturn = false
        remote = nil
        flightError = nil
        selectionError = nil
        request = lookup
    }

    private func choose(_ item: FollowCandidate) {
        do { try model.followCandidate(item) }
        catch { selectionError = error.localizedDescription }
    }
}

private extension FlightLookup.Kind {
    var title: String {
        switch self {
        case .callsign: "Call sign"
        case .hex: "ICAO address"
        case .registration: "Registration"
        }
    }

    var hint: String {
        switch self {
        case .callsign: "Enter a full ICAO call sign, such as UAL123."
        case .hex: "Enter a six-digit hexadecimal aircraft address."
        case .registration: "Enter an aircraft registration, such as N12345."
        }
    }
}
