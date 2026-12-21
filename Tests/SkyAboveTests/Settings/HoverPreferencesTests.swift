import Foundation
import Testing
@testable import SkyAbove

struct HoverPreferencesTests {
    @Test(arguments: [false, true])
    func retiredTrailAndDelayKeysPreserveOtherSettings(labels: Bool) throws {
        let expected = Preferences(span: 360, mapStyle: .explore, labels: labels)
        let data = try JSONEncoder().encode(expected)
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["trails"] = !labels
        fields["hoverHideDelay"] = 10

        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONSerialization.data(withJSONObject: fields), forKey: Preferences.key)
        let restored = Preferences.load(from: defaults)
        #expect(restored == expected)

        restored.save(to: defaults)
        let saved = try #require(defaults.data(forKey: Preferences.key))
        let updated = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        #expect(updated["trails"] == nil)
        #expect(updated["hoverHideDelay"] == nil)
        #expect(Preferences.load(from: defaults) == expected)
    }
}
