import SwiftUI
import Testing
@testable import SkyAbove

@MainActor
struct ControlPanelTests {
    @Test func commandQQuitsAndCommandWClosesOnlyTheWindow() throws {
        _ = NSApplication.shared
        let menu = try #require(ControlPanel.makeMainMenu().items.first?.submenu)
        let quitCommands = menu.items.filter { $0.keyEquivalent == "q" }
        #expect(quitCommands.count == 1)
        let quit = try #require(quitCommands.first)
        #expect(quit.keyEquivalentModifierMask == .command)
        #expect(quit.action == #selector(NSApplication.terminate(_:)))
        #expect(quit.target === NSApp)
        let close = try #require(menu.items.first { $0.keyEquivalent == "w" })
        #expect(close.keyEquivalentModifierMask == .command)
        #expect(close.action == #selector(NSWindow.performClose(_:)))
    }

    @Test func statusMenuSeparatesWallpaperControlFromQuitting() throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        defer { app.mainMenu = previousMenu }
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [] })
        defer { model.stop() }
        let panel = ControlPanel(model: model, updates: nil)
        let menu = panel.makeStatusMenu()
        let settings = try #require(menu.item(withTitle: "Settings…"))
        #expect(settings.target === panel)
        let quit = try #require(menu.item(withTitle: "Quit SkyAbove"))
        #expect(quit.action == #selector(NSApplication.terminate(_:)))
        #expect(quit.target === app)
        #expect(quit.keyEquivalent == "q")
        #expect(quit.keyEquivalentModifierMask == .command)

        let off = try #require(menu.item(withTitle: "Turn Off Wallpaper"))
        #expect(off.keyEquivalent.isEmpty)
        menu.performActionForItem(at: menu.index(of: off))
        #expect(model.settings.wallpaperEnabled == false)
        #expect(Preferences.load(from: defaults).wallpaperEnabled == false)
        let updated = panel.makeStatusMenu()
        let on = try #require(updated.item(withTitle: "Turn On Wallpaper"))
        updated.performActionForItem(at: updated.index(of: on))
        #expect(model.settings.wallpaperEnabled)
        #expect(Preferences.load(from: defaults).wallpaperEnabled)
    }

    @Test(arguments: [1, 2])
    func menuBarShowsAnUprightHollowAirplaneWithoutARing(_ scale: Int) throws {
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try #require(item.button)
        ControlPanel.setReminder(nil, on: button)
        let image = try #require(button.image)
        #expect(image.isTemplate)
        let size = NSSize(width: 18, height: 18)
        #expect(image.size == size)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 18 * scale, pixelsHigh: 18 * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = size
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let bounds = NSRect(origin: .zero, size: size)
        context.cgContext.clear(bounds)
        image.draw(in: bounds)

        // Across the upper fuselage only the two sides should have ink.
        let row = try (0..<bitmap.pixelsWide).map { x in
            try #require(bitmap.colorAt(x: x, y: 4 * scale)).alphaComponent
        }
        #expect(row.prefix(6 * scale).allSatisfy { $0 < 0.1 })
        #expect(row[7 * scale] > 0.6)
        #expect(row[9 * scale] < 0.2)
        #expect(row[11 * scale - 1] > 0.6)
        #expect(row.suffix(6 * scale).allSatisfy { $0 < 0.1 })
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func onlySystemModeFollowsTheMac(_ name: NSAppearance.Name) throws {
        let system = try #require(NSAppearance(named: name))
        #expect(!AppearanceMode.light.isDark(system: system))
        #expect(AppearanceMode.dark.isDark(system: system))
        #expect(AppearanceMode.system.isDark(system: system) == (name == .darkAqua))
    }

    @Test func windowSizeIsIndependentOfSwiftUIContent() throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = try AppModel(atlas: MapData(), defaults: defaults)
        let window = ControlPanel.makeWindow(model: model)
        defer { window.close() }

        #expect(window.styleMask.contains(.resizable) == false)
        let hosting = try #require(window.contentView as? NSHostingView<Controls>)
        #expect(hosting.sizingOptions.isEmpty)
    }

    @Test(arguments: [
        CGRect(x: 0, y: 88, width: 2560, height: 1322),
        CGRect(x: -1920, y: -200, width: 1920, height: 1010)
    ])
    func centersOnTheTargetDisplay(_ area: CGRect) {
        let frame = ControlPanel.frame(in: area)
        #expect(frame.size == CGSize(width: 472, height: 744))
        #expect(frame.midX == area.midX)
        #expect(frame.midY == area.midY)
    }

    @Test(arguments: [
        CGRect(x: 0, y: 30, width: 800, height: 500),
        CGRect(x: -440, y: 30, width: 440, height: 900),
        CGRect(x: -440, y: 30, width: 440, height: 680)
    ])
    func fitsConstrainedDisplays(_ area: CGRect) {
        let frame = ControlPanel.frame(in: area)
        #expect(area.insetBy(dx: 8, dy: 8).contains(frame))
        #expect(frame.width == min(area.width - 16, 472))
        #expect(frame.height == min(area.height - 16, 744))
        #expect(frame.midX == area.midX)
        #expect(frame.midY == area.midY)
    }

    @Test(arguments: [744.0, 706.0, 664.0, 446.0])
    func previewShrinksBeforeSettingsNeedToScroll(_ height: CGFloat) {
        let preview = SettingsLayout.previewHeight(in: height, compact: false)
        #expect((96...176).contains(preview))
        #expect(height - preview == min(568, height - 96))
        #expect(SettingsLayout.previewHeight(in: height, compact: true) == 76)
    }
}
