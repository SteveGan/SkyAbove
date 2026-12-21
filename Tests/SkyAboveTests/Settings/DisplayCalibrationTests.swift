import Foundation
import Testing
@testable import SkyAbove

struct DisplayCalibrationTests {
    private let locale = Locale(identifier: "en_US")
    private let wide = DisplayInfo(id: "A", name: "Display",
                                   frame: CGRect(x: 0, y: 0, width: 1600, height: 900), scale: 2,
                                   physicalSize: CGSize(width: 598.380359, height: 340.770181))
    private let rotated = DisplayInfo(id: "A", name: "Display",
                                      frame: CGRect(x: 0, y: 0, width: 900, height: 1600), scale: 2,
                                      physicalSize: CGSize(width: 340.770181, height: 598.380359),
                                      isRotated: true)
    private let unknown = DisplayInfo(id: "B", name: "Display",
                                      frame: CGRect(x: 1600, y: 0, width: 1600, height: 900), scale: 1)

    @Test func existingSettingsDecodeWithoutCalibration() throws {
        let previous = Data(#"{"mode":"span","anchor":"B","profiles":{}}"#.utf8)
        let saved = try JSONDecoder().decode(DisplayPreferences.self, from: previous)
        #expect(saved.mode == .span)
        #expect(saved.anchor == "B")
        #expect(saved.calibratedSize(for: wide) == nil)
    }

    @Test func retiredStylesPreserveIndependentAndSpanningProfilesAndCalibration() throws {
        var expected = DisplayPreferences()
        expected.mode = .span
        expected.anchor = wide.id
        expected.prepare([wide, unknown], using: Preferences(span: 320, flights: false))
        expected.profiles[wide.id]?.span = 720
        expected.profiles[unknown.id]?.mapStyle = .christmas
        expected.setCalibratedSize(CGSize(width: 600, height: 335), for: wide)

        let data = try JSONEncoder().encode(expected)
        var saved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var profiles = try #require(saved["profiles"] as? [String: [String: Any]])
        profiles[wide.id, default: [:]]["mapStyle"] = "ink"
        profiles["span", default: [:]]["mapStyle"] = "ripples"
        saved["profiles"] = profiles

        let previous = try JSONSerialization.data(withJSONObject: saved)
        let restored = try JSONDecoder().decode(DisplayPreferences.self, from: previous)
        #expect(restored == expected)
    }

    @Test func calibrationFollowsHardwareAcrossRotationAndModeChanges() throws {
        var settings = DisplayPreferences()
        settings.mode = .span
        settings.anchor = unknown.id
        settings.setCalibratedSize(CGSize(width: 335, height: 600), for: rotated)
        settings.setCalibratedSize(CGSize(width: 480, height: 275), for: unknown)
        settings.setCalibratedSize(.zero, for: wide)
        var saved = try JSONDecoder().decode(DisplayPreferences.self, from: JSONEncoder().encode(settings))
        #expect(saved.calibratedSize(for: wide) == CGSize(width: 600, height: 335))
        #expect(saved.calibratedSize(for: rotated) == CGSize(width: 335, height: 600))
        saved.mode = .independent
        saved.setCalibratedSize(nil, for: wide)
        #expect(saved.calibratedSize(for: rotated) == nil)
        #expect(saved.calibratedSize(for: unknown) == CGSize(width: 480, height: 275))
        #expect(saved.anchor == unknown.id)
    }

    @Test func validatesPhysicalDimensionsAndAspectRatioInEitherOrientation() {
        for size in [CGSize(width: 10, height: 80), CGSize(width: 10_000, height: 1250)] {
            #expect(DisplayPreferences.isValidSize(size))
            #expect(DisplayPreferences.isValidSize(CGSize(width: size.height, height: size.width)))
        }
        for size in [CGSize(width: 9.99, height: 20), CGSize(width: 10_001, height: 2000),
                     CGSize(width: 20, height: 161), CGSize(width: CGFloat.nan, height: 200),
                     CGSize(width: 200, height: CGFloat.infinity)] {
            #expect(DisplayPreferences.isValidSize(size) == false)
            #expect(DisplayPreferences.isValidSize(CGSize(width: size.height, height: size.width)) == false)
        }
    }

    @Test func automaticSizeIsRoundedOnlyForDisplayAndCanBeRestored() throws {
        let screens = [wide, unknown]
        var draft = DisplayCalibrationDraft()
        draft.refresh(screens, locale: locale) { _ in nil }
        try #require(draft.entries.count == 2)
        #expect(draft.entries[0].width == "598.38")
        #expect(draft.entries[0].height == "340.77")
        #expect(draft.entries[1].width.isEmpty)
        #expect(draft.sizes(for: screens) == [:])
        draft.entries[0].width = "601.2"
        #expect(draft.sizes(for: screens) == ["A": CGSize(width: 601.2, height: 340.770181)])
        draft.entries[0].restoreAutomatic()
        #expect(draft.entries[0].width == "598.38")
        #expect(draft.sizes(for: screens) == [:])
    }

    @Test(arguments: ["", "600mm", "1.2.3", "99999", "12", "0", "-100"])
    func oneInvalidFieldBlocksTheWholeSubmission(_ value: String) {
        let screens = [wide, unknown]
        var draft = DisplayCalibrationDraft()
        draft.refresh(screens, locale: locale) { _ in CGSize(width: 600, height: 330) }
        draft.entries[0].height = "335"
        draft.entries[1].width = value
        #expect(draft.sizes(for: screens) == nil)
        draft.entries[1].restoreAutomatic()
        #expect(draft.sizes(for: screens) == ["A": CGSize(width: 600, height: 335)])
    }

    @Test func hotPlugAndRotationPreservePendingEditsAndRejectStaleLayouts() {
        let screens = [wide, unknown]
        let changed = [unknown, rotated]
        let french = Locale(identifier: "fr_FR")
        var draft = DisplayCalibrationDraft()
        draft.refresh(screens, locale: french) { _ in CGSize(width: 610, height: 350) }
        draft.entries[0].width = "617,25"
        draft.entries[1].restoreAutomatic()
        #expect(draft.sizes(for: changed) == nil)
        draft.refresh(changed, locale: french) { _ in CGSize(width: 610, height: 350) }
        #expect(draft.entries.map(\.number) == [1, 2])
        #expect(draft.entries[0].automatic)
        #expect(draft.entries[1].height == "617,25")
        #expect(draft.sizes(for: changed) == ["A": CGSize(width: 350, height: 617.25)])
        draft.refresh([unknown], locale: french) { _ in nil }
        #expect(draft.sizes(for: [unknown]) == [:])
        draft.refresh(screens, locale: french) { _ in CGSize(width: 610, height: 350) }
        #expect(draft.sizes(for: screens) == ["A": CGSize(width: 610, height: 350)])
    }
}
