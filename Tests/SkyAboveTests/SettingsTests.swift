import AppKit
import Foundation
import Testing
@testable import SkyAbove

struct SettingsTests {
    @Test(arguments: ["", " ", " \t\n "])
    func blankLocationSearchOffersNoCities(_ query: String) throws {
        let atlas = try MapData()
        #expect(PlaceSearch.cities(for: query, in: atlas).isEmpty)
        #expect(PlaceSearch.coordinates(query) == nil)
    }

    @Test func locationSearch() throws {
        let atlas = try MapData()
        #expect(PlaceSearch.cities(for: "Seattle", in: atlas).first?.name == "Seattle")
        #expect(PlaceSearch.cities(for: "sao paulo", in: atlas).contains { $0.name == "São Paulo" })
        #expect(PlaceSearch.coordinates(" 17.0, -179.98 ") == GeoPoint(latitude: 17, longitude: -179.98))
        for invalid in ["0, 181", "-91, 122", "nan,0", "0,0,", "Seattle"] {
            #expect(PlaceSearch.coordinates(invalid) == nil)
        }
    }

    @Test @MainActor func privacyAndLocationFallback() throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = try AppModel(atlas: MapData(), defaults: defaults)
        let city = GeoPoint(latitude: 35.68, longitude: 139.76)
        let fix = GeoPoint(latitude: -33.86, longitude: 151.21)
        model.choose(point: city, name: "Tokyo")
        model.located(.fix(fix))
        #expect(model.center == fix)
        #expect(model.settings.automatic)
        let saved = Preferences.load(from: defaults)
        #expect(saved.automatic)
        #expect(saved.fixedCenter == city)
        model.located(.unavailable)
        #expect(model.center == fix)
        #expect(model.hasLocationFix)
        model.located(.denied)
        #expect(model.center == city)
        #expect(!model.hasLocationFix)
        model.setSleeping(true)
        model.located(.fix(fix))
        #expect(model.center == city)
        model.setSleeping(false)
        model.located(.fix(fix))
        #expect(model.center == fix)
        model.choose(point: city, name: "Tokyo")
        #expect(!Preferences.load(from: defaults).automatic)
    }

    @Test(arguments: [180, 181, 517, 999, 1_000])
    func widthAndUnitsRoundTrip(_ span: Int) throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Preferences(span: span, units: .imperial, placeNames: false)
        settings.save(to: defaults)
        #expect(Preferences.load(from: defaults) == settings)
    }

    @Test func widthUsesWholeKilometersOrRoundedMiles() {
        #expect(Preferences().units == .metric)
        #expect(Preferences.widthRange == 180...1_000)
        #expect(DisplayUnits.metric.widthLabel(kilometers: 517) == "517 km")
        #expect(DisplayUnits.imperial.widthLabel(kilometers: 180) == "112 mi")
        #expect(DisplayUnits.imperial.widthLabel(kilometers: 640) == "398 mi")
        #expect(DisplayUnits.imperial.widthLabel(kilometers: 1_000) == "621 mi")
    }

    @Test(arguments: [0, 179, 1_001])
    func invalidSavedSettingsAreRejected(_ span: Int) throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = Preferences()
        settings.span = span
        settings.save(to: defaults)
        #expect(Preferences.load(from: defaults) == Preferences())
    }

    @Test func overlappingSleepAndWake() {
        var power = PowerState()
        let events = [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
            NSWorkspace.didWakeNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification
        ]
        let result = events.map { power.isAsleep(after: $0) }
        #expect(result == [true, true, true, true, true, false])
    }
}
