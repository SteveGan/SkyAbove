import Foundation

/// Prefer exact subscriptions and use the live label when a pattern matches.
struct SubscriptionMatcher {
    private var flightNumbers = [String: String]()
    private var satelliteNames = Set<String>()
    private var flightPatterns = [SubscriptionPattern]()
    private var satellitePatterns = [SubscriptionPattern]()

    init(_ subscriptions: [TrafficSubscription]) {
        for item in subscriptions where !item.isHidden {
            switch (item.kind, item.pattern) {
            case (.flight, let pattern?): flightPatterns.append(pattern)
            case (.satellite, let pattern?): satellitePatterns.append(pattern)
            case (.flight, nil): flightNumbers[item.matchKey] = item.value
            case (.satellite, nil): satelliteNames.insert(item.matchKey)
            }
        }
    }

    func label(for flight: Flight) -> String? {
        guard let key = flight.subscriptionKey else { return nil }
        if let saved = flightNumbers[key] { return saved }
        return flightPatterns.contains { $0.matches(flight.label) } ? flight.label : nil
    }

    func label(for satellite: Satellite) -> String? {
        guard !satelliteNames.isEmpty || !satellitePatterns.isEmpty,
              !satellite.label.hasPrefix("NORAD ") else { return nil }
        if !satelliteNames.isEmpty, satelliteNames.contains(TrafficSubscription.satelliteKey(satellite.label)) {
            return satellite.label
        }
        return satellitePatterns.contains { $0.matches(satellite.label) } ? satellite.label : nil
    }
}
