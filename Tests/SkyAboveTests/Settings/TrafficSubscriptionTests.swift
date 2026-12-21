import Foundation
import Testing
@testable import SkyAbove

struct TrafficSubscriptionTests {
    @Test(arguments: [
        (" ua 123 ", "UAL123"), ("UA0123", "UAL123"), ("dl-007", "DAL7"),
        ("AS123", "ASA123"), ("b6001", "JBU1"), ("3u8888", "CSC8888"),
        ("ca 981", "CCA981"), ("MU588", "CES588"), ("cz328", "CSN328")
    ])
    func onlyLegacyEntriesTranslateAirlineCodes(ticket: String, callsign: String) throws {
        let subscription = try #require(TrafficSubscription(kind: .flight, value: ticket))
        let radio = try #require(TrafficSubscription(kind: .flight, value: callsign))
        #expect(subscription.matchKey == subscription.value)
        #expect(subscription.id != radio.id)
        #expect(subscription.matches(radio) == false)
        #expect(subscription.migratedFromTicketNumber == radio)
        #expect(TrafficSubscription.flightKey(" \(callsign.lowercased())  ") == radio.matchKey)
    }

    @Test func callSignsAreExactAndIndependentOfSatelliteNames() throws {
        let flight = try #require(TrafficSubscription(kind: .flight, value: " UAL-123 "))
        #expect(flight.value == "UAL123")
        #expect(flight.matchKey == TrafficSubscription.flightKey("UAL0123"))
        #expect(flight.matchKey != TrafficSubscription.flightKey("UAL1234"))
        #expect(flight.matchKey != TrafficSubscription.flightKey("UAL123A"))
        #expect(flight.id != TrafficSubscription(kind: .satellite, value: "UAL123")?.id)
        #expect(TrafficSubscription.flightKey("BAW01A") == "BAW01A")
        #expect(TrafficSubscription.flightKey("N001XZ") == "N001XZ")
        #expect(TrafficSubscription.flightKey("ZZ001") == "ZZ001")
    }

    @Test(arguments: [("iss", "ISS (ZARYA)"), ("Tiangong", "CSS (TIANHE)"), ("HUBBLE", "HST")])
    func exactSatelliteNamesDoNotExpandAliases(name: String, alias: String) throws {
        let named = try #require(TrafficSubscription(kind: .satellite, value: name))
        let other = try #require(TrafficSubscription(kind: .satellite, value: alias))
        #expect(named.id != other.id)
        #expect(named.matchKey == name.uppercased())
        #expect(named.matches(other) == false)
    }

    @Test func satelliteNamesPreserveDistinguishingParts() throws {
        let name = try #require(TrafficSubscription(kind: .satellite, value: "  NOAA   19 "))
        #expect(name.value == "NOAA 19")
        #expect(name.matchKey == TrafficSubscription.satelliteKey("noaa 19"))
        #expect(name.matchKey != TrafficSubscription.satelliteKey("NOAA 1"))
        #expect(TrafficSubscription.satelliteKey("starlink-123") != TrafficSubscription.satelliteKey("STARLINK-1234"))
    }

    @Test(arguments: ["", " ", "--", "A", "ABC123456", "A@1", "UA123\nCB4"])
    func invalidFlightInput(_ input: String) {
        #expect(TrafficSubscription(kind: .flight, value: input) == nil)
    }

    @Test(arguments: ["", " ", "0", "-9", "25544", "NORAD", "norad 025544", "NORAD abc", "%%%", "ISS\nHST",
                      String(repeating: "A", count: 49)])
    func invalidSatelliteInput(_ input: String) {
        #expect(TrafficSubscription(kind: .satellite, value: input) == nil)
    }

    @Test(arguments: TrafficSubscription.Kind.allCases, [false, true])
    func visibilityPersistsWithoutChangingSubscriptionIdentity(kind: TrafficSubscription.Kind, isRegex: Bool) throws {
        let visible = try #require(TrafficSubscription(kind: kind, value: "UAL123", isRegex: isRegex))
        let legacy = Data("""
        {"kind":"\(kind.rawValue)","value":"UAL123","isRegex":\(isRegex)}
        """.utf8)
        let decoder = JSONDecoder()
        #expect(visible.isHidden == false)
        #expect(try decoder.decode(TrafficSubscription.self, from: legacy) == visible)

        var hidden = visible
        hidden.isHidden = true
        let restored = try decoder.decode(TrafficSubscription.self, from: JSONEncoder().encode(hidden))
        #expect(restored.isHidden)
        #expect(restored.id == visible.id)
        #expect(restored.matches(visible))
        #expect(restored != visible)
    }

    @Test func preferencesDeduplicateCallSignsAndSatelliteNames() throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let flight = try #require(TrafficSubscription(kind: .flight, value: "UAL0123"))
        let alias = try #require(TrafficSubscription(kind: .flight, value: "UAL123"))
        let satellite = try #require(TrafficSubscription(kind: .satellite, value: "starlink-12345"))
        let duplicate = try #require(TrafficSubscription(kind: .satellite, value: " STARLINK-12345 "))
        Preferences(labels: false, subscriptions: [flight, satellite, alias, duplicate]).save(to: defaults)
        var restored = Preferences.load(from: defaults)
        #expect(restored.labels == false)
        #expect(restored.subscriptions == [flight, satellite])
        #expect(restored.subscriptions.last?.matchKey == "STARLINK-12345")
        #expect(restored.subscriptions.last?.value == "STARLINK-12345")
        restored.subscriptions.removeAll()
        restored.save(to: defaults)
        #expect(Preferences.load(from: defaults).subscriptions.isEmpty)
    }

    @Test func firstLoadMigratesOnlyOldExactTicketsAndKeepsNewEntriesLiteral() throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = try JSONEncoder().encode(Preferences(span: 380, labels: false))
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields.removeValue(forKey: "flightSubscriptionVersion")
        fields["subscriptions"] = [
            ["kind": "flight", "value": "AS123"],
            ["kind": "flight", "value": "ASA0123"],
            ["kind": "flight", "value": "AS123", "isRegex": true],
            ["kind": "satellite", "value": "AS123", "noradID": "99001"],
            ["kind": "flight", "value": "DL007"],
            ["kind": "flight", "value": "AS12B"],
            ["kind": "flight", "value": "ZZ0123"],
            ["kind": "flight", "value": "N001XZ"],
            ["kind": "flight", "value": "UAL0123"]
        ] as [[String: Any]]
        defaults.set(try JSONSerialization.data(withJSONObject: fields), forKey: Preferences.key)
        var upgraded = Preferences.load(from: defaults)
        #expect(upgraded.span == 380)
        #expect(upgraded.labels == false)
        #expect(upgraded.subscriptions.map(\.value) ==
                ["ASA123", "AS123", "AS123", "DAL7", "AS12B", "ZZ0123", "N001XZ", "UAL0123"])
        #expect(upgraded.subscriptions.filter(\.isRegex).map(\.value) == ["AS123"])
        #expect(upgraded.subscriptions.filter { $0.kind == .satellite }.map(\.matchKey) == ["AS123"])

        // The migration must be on disk before the user edits any setting.
        let persisted = try #require(defaults.data(forKey: Preferences.key))
        #expect(try JSONDecoder().decode(Preferences.self, from: persisted) == upgraded)
        let literal = try #require(TrafficSubscription(kind: .flight, value: "AS123"))
        upgraded.subscriptions.append(literal)
        upgraded.save(to: defaults)
        let saved = defaults.data(forKey: Preferences.key)
        #expect(Preferences.load(from: defaults) == upgraded)
        #expect(Preferences.load(from: defaults) == upgraded)
        #expect(defaults.data(forKey: Preferences.key) == saved)
    }

    @Test func legacyPreferencesAndCorruptSubscriptionsPreserveUsableEntries() throws {
        let settings = Preferences(span: 380, flights: false)
        let data = try JSONEncoder().encode(settings)
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["subscriptions"] = nil
        let legacy = try JSONSerialization.data(withJSONObject: fields)
        #expect(try JSONDecoder().decode(Preferences.self, from: legacy) == settings)

        fields["subscriptions"] = [
            ["kind": "future", "value": "ABC"], ["kind": "flight", "value": ""],
            ["kind": "satellite", "value": "ISS", "noradID": "-1"],
            ["kind": "satellite", "value": "ISS"]
        ]
        let mixed = try JSONSerialization.data(withJSONObject: fields)
        let saved = try JSONDecoder().decode(Preferences.self, from: mixed)
        #expect(saved.span == settings.span)
        #expect(saved.flights == false)
        #expect(saved.subscriptions.map(\.value) == ["ISS"])
    }
}
