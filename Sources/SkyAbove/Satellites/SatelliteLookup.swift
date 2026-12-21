import Foundation

extension SatelliteService {
    /// Scan the shared catalog off the service actor. Only the selected
    /// satellite needs propagation before starting a follow session.
    @concurrent
    nonisolated func search(_ query: String, at date: Date) async throws -> [Satellite] {
        let term = TrafficSubscription.satelliteKey(query)
        guard !term.isEmpty else { return [] }
        let numberOnly = term.hasPrefix("NORAD ")
        let number = numberOnly ? String(term.dropFirst("NORAD ".count)) : term
        let numeric = number.allSatisfy(\.isNumber)
        let multipleWords = term.contains(" ")
        let catalog = try await catalogForSearch()
        return try Self.lookup(in: catalog, at: date) { satellite in
            if satellite.id == number { return .exact }
            if !numberOnly {
                // A single-word query can compare directly without splitting
                // and joining every name in the catalog.
                let name = multipleWords ? TrafficSubscription.satelliteKey(satellite.label) : satellite.label.uppercased()
                if name == term { return .exact }
                if name.contains(term) { return .partial }
            }
            return numeric && satellite.id.contains(number) ? .partial : nil
        }
    }

    @concurrent
    nonisolated func matches(_ subscription: TrafficSubscription, at date: Date) async throws -> [Satellite] {
        guard subscription.kind == .satellite else { return [] }
        var rule = subscription
        rule.isHidden = false // Hiding a highlight does not disable an explicit lookup.
        let matcher = SubscriptionMatcher([rule])
        let catalog = try await catalogForSearch()
        return try Self.lookup(in: catalog, at: date) { satellite in
            matcher.label(for: satellite) == nil ? nil : .exact
        }
    }

    private enum Match { case exact, partial }

    private static func lookup(in catalog: [Satellite], at date: Date,
                               match: (Satellite) -> Match?) throws -> [Satellite] {
        // Sort indices so broad searches don't repeatedly copy orbital elements.
        var hits = [(index: Int, rank: Match)]()
        for (index, satellite) in catalog.enumerated() {
            try Task.checkCancellation()
            guard abs(date.timeIntervalSince(satellite.epoch)) <= Satellite.maximumAge,
                  let rank = match(satellite) else { continue }
            hits.append((index, rank))
        }
        hits.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank == .exact }
            let a = catalog[lhs.index], b = catalog[rhs.index]
            return a.label == b.label ? a.id < b.id : a.label < b.label
        }
        try Task.checkCancellation()
        return hits.map { catalog[$0.index] }
    }
}
