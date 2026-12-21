import Foundation
import Testing
@testable import SkyAbove

struct MapStyleSettingsTests {
    private let settings = Preferences(
        palette: .graphite, span: 360, flights: false, satellites: false,
        labels: false, placeNames: false, automatic: true,
        fixedCenter: GeoPoint(latitude: 35.68, longitude: 139.76), cityName: "Tokyo", hasChosenLocation: true
    )

    private func encoded(_ value: Preferences) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func decoded(_ fields: [String: Any]) throws -> Preferences {
        let data = try JSONSerialization.data(withJSONObject: fields)
        return try JSONDecoder().decode(Preferences.self, from: data)
    }

    @Test func mapSourcesAndBuiltInLabels() {
        #expect(Preferences().mapStyle == .satellite)
        #expect(BasemapStyle.allCases == [.explore, .satellite, .christmas])
        #expect(BasemapStyle.allCases.filter(\.isAbstract) == [.christmas])
        #expect(BasemapStyle.allCases.filter(\.includesLabels) == [.explore])
    }

    @Test func upgradeKeepsTheWallpaperOnAndPreservesLayerChoices() throws {
        var fields = try encoded(settings)
        fields["wallpaperEnabled"] = nil
        #expect(try decoded(fields) == settings)
        #expect(try decoded(fields).wallpaperEnabled)
    }

    @Test func missingOrUnknownAppearanceKeepsSettingsAndFollowsSystem() throws {
        #expect(Preferences().appearance == .system)
        var fields = try encoded(settings)
        fields["appearance"] = nil
        #expect(try decoded(fields) == settings)
        fields["appearance"] = "unknown"
        #expect(try decoded(fields) == settings)
    }

    @Test(arguments: AppearanceMode.allCases)
    func remembersAppearance(_ appearance: AppearanceMode) throws {
        var original = settings
        original.appearance = appearance
        #expect(try decoded(encoded(original)) == original)
    }

    @Test func missingOrUnknownUnitsUseMetricAndPreserveExistingSettings() throws {
        var fields = try encoded(settings)
        fields["units"] = nil
        #expect(try decoded(fields) == settings)
        fields["units"] = "unknown"
        #expect(try decoded(fields) == settings)

        fields["palette"] = nil
        var expected = settings
        expected.palette = .pacific
        #expect(try decoded(fields) == expected)
    }

    @Test(arguments: BasemapStyle.allCases)
    func upgradeDropsMutedAndPreservesOtherSettings(style: BasemapStyle) throws {
        var original = settings
        original.mapStyle = style
        original.appearance = .dark
        var fields = try encoded(original)
        fields["exploreMuted"] = true
        let restored = try decoded(fields)
        #expect(restored == original)
        let saved = try encoded(restored)
        #expect(saved["exploreMuted"] == nil)
    }

    @Test(arguments: ["driving", "blueMarble", "nasa", "ink", "ripples", "futureStyle"])
    func retiredStylesPreserveOtherSettings(style: String) throws {
        var fields = try encoded(settings)
        fields["mapStyle"] = style
        fields["clouds"] = true
        fields["cloudOpacity"] = 0.73
        var expected = settings
        expected.mapStyle = style == "driving" ? .explore : .satellite
        let restored = try decoded(fields)
        #expect(restored == expected)

        let saved = try encoded(restored)
        #expect(saved["mapStyle"] as? String == expected.mapStyle.rawValue)
        #expect(saved["clouds"] == nil)
        #expect(saved["cloudOpacity"] == nil)
    }

    @Test(arguments: BasemapStyle.allCases)
    func persistsStyleAndIgnoresStaleLegacyKey(style: BasemapStyle) throws {
        var original = settings
        original.mapStyle = style
        var fields = try encoded(original)
        #expect(fields["mapStyle"] as? String == style.rawValue)
        #expect(fields["appleMaps"] == nil)
        #expect(try decoded(fields) == original)
        fields["appleMaps"] = false
        #expect(try decoded(fields) == original)
    }

    @Test(arguments: [false, true])
    func olderSettingsWithoutMapStyleUseSatellite(appleMaps: Bool) throws {
        var fields = try encoded(settings)
        fields["mapStyle"] = nil
        #expect(try decoded(fields) == settings)
        fields["appleMaps"] = appleMaps
        #expect(try decoded(fields) == settings)
    }
}
