import Foundation
import Testing
@testable import SkyAbove

struct SatelliteSubscriptionTests {
    private func satellite(_ id: String, _ label: String) throws -> Satellite {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15.499, eccentricity: 0.0007,
                                                inclination: 51.63, node: 116, perigee: 137,
                                                anomaly: 302, bStar: 0.0001))
        return Satellite(id: id, label: label, epoch: .distantPast, orbit: orbit)
    }

    private func legacy(_ entries: [[String: Any]]) throws -> Preferences {
        let data = try JSONEncoder().encode(Preferences())
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields.removeValue(forKey: "pendingSatelliteIDs")
        fields["subscriptions"] = entries
        return try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    @Test func oldCatalogSelectionsMergeByNameAndStopFollowingRenamedObjects() throws {
        let settings = try legacy([
            ["kind": "satellite", "value": "FLOCK", "noradID": "50001"],
            ["kind": "satellite", "value": "flock", "noradID": "50002"],
            ["kind": "satellite", "value": "FLOCK"]
        ])
        #expect(settings.subscriptions.map(\.value) == ["FLOCK"])
        let saved = try JSONEncoder().encode(settings)
        #expect(!String(decoding: saved, as: UTF8.self).contains("noradID"))
        let matcher = SubscriptionMatcher(settings.subscriptions)
        #expect(try matcher.label(for: satellite("50001", "FLOCK 1")) == nil)
        #expect(try matcher.label(for: satellite("50002", "FLOCK")) == "FLOCK")
        #expect(try matcher.label(for: satellite("50003", "Flock")) == "Flock")
    }

    @Test func numbersSavedOfflineBecomeNamesOnlyOnceACatalogIsAvailable() throws {
        var settings = try legacy([
            ["kind": "satellite", "value": "50001"],
            ["kind": "satellite", "value": "50002"],
            ["kind": "satellite", "value": "50003"],
            ["kind": "satellite", "value": "50004", "isRegex": true],
            ["kind": "satellite", "value": "-5"]
        ])
        #expect(settings.pendingSatelliteIDs == ["50001", "50002", "50003"])
        #expect(settings.subscriptions.map(\.value) == ["50004"])
        let flock = try satellite("50001", "FLOCK")
        #expect(SubscriptionMatcher(settings.subscriptions).label(for: flock) == nil)
        try settings.resolveSatelliteNames(in: [flock, satellite("50002", "FLOCK"), satellite("50003", "NORAD 50003")])
        #expect(settings.pendingSatelliteIDs == ["50003"])
        #expect(settings.subscriptions.map(\.value) == ["50004", "FLOCK"])
        settings = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
        try settings.resolveSatelliteNames(in: [satellite("50001", "NEW NAME"), satellite("50003", "SKYLARK 3")])
        #expect(settings.pendingSatelliteIDs.isEmpty)
        #expect(settings.subscriptions.map(\.value) == ["50004", "FLOCK", "SKYLARK 3"])
    }

    @Test func regexSearchesOnlyNamesIncludingAnyDigitsInThem() throws {
        let digits = try #require(TrafficSubscription(kind: .satellite, value: "50001", isRegex: true))
        let matcher = SubscriptionMatcher([digits])
        #expect(try matcher.label(for: satellite("50001", "SKYLARK 3")) == nil)
        #expect(try matcher.label(for: satellite("50001", "NORAD 50001")) == nil)
        #expect(try matcher.label(for: satellite("50002", "STARLINK-50001")) == "STARLINK-50001")
    }
}
