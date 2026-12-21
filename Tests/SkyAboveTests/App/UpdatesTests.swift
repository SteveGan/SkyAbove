import AppKit
import Testing
@testable import SkyAbove

struct UpdatesTests {
    private func packagingInfo() throws -> [String: Any] {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
        let root = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "Packaging/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: Any])
    }

    @Test func automaticChecksDefaultToOnWithoutAutomaticInstallation() throws {
        let info = try packagingInfo()
        #expect(info["SUEnableAutomaticChecks"] as? Bool == true)
        #expect(info["SUPromptUserOnFirstLaunch"] == nil)
        #expect(info["SUScheduledCheckInterval"] as? Int == 86_400)
        #expect(info["SUAutomaticallyUpdate"] as? Bool == false)
    }

    @Test func updatesRequireSignedFeedsAndArchives() throws {
        let info = try packagingInfo()
        let key = try #require(info["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: key)?.count == 32)
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect(info["SURequireSignedFeed"] as? Bool == true)
        #expect(info["SURequireFeedBundleIdentifier"] as? Bool == true)
        let feed = try #require(info["SUFeedURL"] as? String)
        #expect(feed.hasPrefix("https://"))
        #expect(feed.hasSuffix("/releases/latest/download/appcast.xml"))
    }

    @MainActor
    @Test func menuBarBadgeIncludesAnAccessibleVersionAndClears() throws {
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try #require(item.button)
        ControlPanel.setReminder(nil, on: button)
        let ordinary = try #require(button.image)
        ControlPanel.setReminder("1.1", on: button)
        #expect(button.image !== ordinary)
        #expect(button.image?.isTemplate == true)
        #expect(button.toolTip == "SkyAbove 1.1 is available")
        #expect(button.accessibilityLabel() == "SkyAbove 1.1 is available")
        ControlPanel.setReminder(nil, on: button)
        #expect(button.toolTip == "SkyAbove")
        #expect(button.accessibilityLabel() == "SkyAbove")
        #expect(button.image?.size == ordinary.size)
    }
}
