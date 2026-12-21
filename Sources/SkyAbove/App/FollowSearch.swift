import Foundation

/// Searching does not move the map or publish traffic to other displays.
struct FollowSearch {
    enum Failure: LocalizedError {
        case offline, flightsOff, satellitesOff, expired, unsupported

        var errorDescription: String? {
            switch self {
            case .offline: "Turn on the wallpaper and connect to the internet to follow an object."
            case .flightsOff: "Turn on Flights to follow an aircraft."
            case .satellitesOff: "Turn on Satellites to follow a satellite."
            case .expired: "This position is no longer available. Search again."
            case .unsupported: "Apple Maps can’t show this position at the current range."
            }
        }
    }

    let aircraft: FlightService
    let orbits: SatelliteService
    let reports: [Flight]
    let date: Date
    let online: Bool
    let flightsEnabled: Bool
    let satellitesEnabled: Bool

    func check(_ kind: Marker.Kind) throws {
        guard online else { throw Failure.offline }
        if kind == .aircraft && !flightsEnabled { throw Failure.flightsOff }
        if kind == .satellite && !satellitesEnabled { throw Failure.satellitesOff }
    }

    func satellites(_ term: String) async throws -> [FollowCandidate] {
        try check(.satellite)
        let matches = try await orbits.search(term, at: date)
        try Task.checkCancellation()
        return matches.map(FollowCandidate.satellite)
    }

    func cachedFlights(_ term: String) -> [FollowCandidate] {
        guard online, flightsEnabled, !term.isEmpty else { return [] }
        return reports.filter {
            ($0.label.localizedStandardContains(term) || $0.id.localizedStandardContains(term)
                || $0.registration?.localizedStandardContains(term) == true) && $0.position(at: date) != nil
        }.map(FollowCandidate.flight)
    }

    func worldwide(_ lookup: FlightLookup) async throws -> [FollowCandidate] {
        try check(.aircraft)
        let results = try await aircraft.lookup(lookup)
        try Task.checkCancellation()
        return results.map(FollowCandidate.flight)
    }

    func matches(_ item: TrafficSubscription) async throws -> [FollowCandidate] {
        if item.kind == .satellite {
            try check(.satellite)
            let matches = try await orbits.matches(item, at: date)
            try Task.checkCancellation()
            return matches.map(FollowCandidate.satellite)
        }
        try check(.aircraft)
        if let pattern = item.pattern {
            return reports.filter {
                $0.subscriptionKey != nil && pattern.matches($0.label) && $0.position(at: date) != nil
            }.map(FollowCandidate.flight)
        }
        guard let lookup = FlightLookup(item.value, kind: .callsign) else { return [] }
        let local = reports.filter { $0.subscriptionKey == item.matchKey && $0.position(at: date) != nil }
        // A local match alone can't disambiguate a reused call sign worldwide.
        let remote: [Flight]
        do {
            remote = try await aircraft.lookup(lookup)
        } catch {
            try Task.checkCancellation()
            guard !local.isEmpty else { throw error }
            return local.map(FollowCandidate.flight)
        }
        try Task.checkCancellation()
        return Self.merging(local, into: remote).map(FollowCandidate.flight)
    }

    /// Retain the newest report per address when a worldwide lookup overlaps a
    /// region, or a region briefly omits a followed aircraft.
    static func merging(_ additions: [Flight], into reports: [Flight]) -> [Flight] {
        guard !additions.isEmpty else { return reports }
        var result = reports
        for flight in additions {
            if let index = result.firstIndex(where: { $0.id == flight.id }) {
                if result[index].observedAt < flight.observedAt { result[index] = flight }
            } else {
                result.append(flight)
            }
        }
        return result
    }
}
