import Foundation
import Testing
@testable import SkyAbove

struct SubscriptionPatternTests {
    @Test(arguments: ["", "  ", "(", "[", #"a\"#, "AA\nBA", "\nUAL"])
    func invalidExpressionsCannotBeSaved(_ input: String) {
        #expect(TrafficSubscription(kind: .flight, value: input, isRegex: true) == nil)
        #expect(TrafficSubscription(kind: .satellite, value: input, isRegex: true) == nil)
    }

    @Test func matchingPreservesEscapesAndMeaningfulWhitespace() throws {
        let digits = try #require(SubscriptionPattern(#"^ual\d+$"#))
        #expect(digits.matches("UAL0123"))
        #expect(digits.matches("UALDDD") == false)
        #expect(digits.matches("XUAL12") == false)
        let trailingSpace = try #require(SubscriptionPattern("noaa "))
        #expect(trailingSpace.matches("NOAA 19"))
        #expect(trailingSpace.matches("NOAA-19") == false)
    }

    @Test func identicalTextRemainsIndependentAcrossCategoriesAndModes() throws {
        let flight = try #require(TrafficSubscription(kind: .flight, value: "UAL123"))
        let pattern = try #require(TrafficSubscription(kind: .flight, value: "UAL123", isRegex: true))
        let satellite = try #require(TrafficSubscription(kind: .satellite, value: "UAL123", isRegex: true))
        #expect(Set([flight.id, pattern.id, satellite.id]).count == 3)
        #expect(pattern.matches(flight) == false)
        #expect(flight.matches(pattern) == false)
        #expect(pattern.matches(satellite) == false)
    }

    @Test func preferencesKeepLegacyEntriesAndRestoreOnlyValidDistinctPatterns() throws {
        let data = try JSONEncoder().encode(Preferences())
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pattern: [String: Any] = ["kind": "flight", "value": #"^ual\d+$"#, "isRegex": true]
        fields["subscriptions"] = [
            ["kind": "flight", "value": "UA123"],
            ["kind": "satellite", "value": "FLOCK", "noradID": "50001"],
            ["kind": "satellite", "value": "[", "isRegex": true],
            ["kind": "satellite", "value": "ISS", "noradID": "25544", "isRegex": true],
            pattern, pattern,
            ["kind": "satellite", "value": "FLOCK", "isRegex": true]
        ] as [[String: Any]]
        let saved = try JSONSerialization.data(withJSONObject: fields)
        let preferences = try JSONDecoder().decode(Preferences.self, from: saved)
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences))
        #expect(restored == preferences)
        #expect(restored.subscriptions.map(\.value) == ["UA123", "FLOCK", #"^ual\d+$"#, "FLOCK"])
        #expect(restored.subscriptions.map(\.isRegex) == [false, false, true, true])
        #expect(restored.subscriptions.map(\.matchKey) == ["UA123", "FLOCK", #"^ual\d+$"#, "FLOCK"])
        let regex = try #require(restored.subscriptions.first(where: \.isRegex)?.pattern)
        #expect(regex.matches("UAL0123"))
    }
}
