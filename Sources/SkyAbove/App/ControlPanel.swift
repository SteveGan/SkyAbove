import SwiftUI

@MainActor
final class ControlPanel: NSObject, NSWindowDelegate {
    private static let preferredSize = SettingsLayout.panelSize
    private let updates: AppUpdates?
    private lazy var window: NSWindow = {
        let window = Self.makeWindow(model: model, updates: updates)
        window.delegate = self
        return window
    }()
    private let status: NSStatusItem
    private let model: AppModel
    private var statusPressAtResign: UInt32?

    init(model: AppModel, updates: AppUpdates?) {
        self.model = model
        self.updates = updates
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        if let button = status.button {
            Self.setReminder(nil, on: button)
            updates?.onReminderChanged = { [weak button] version in
                if let button { Self.setReminder(version, on: button) }
            }
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        NSApp.mainMenu = Self.makeMainMenu()
    }

    static func setReminder(_ version: String?, on button: NSStatusBarButton) {
        let label = version.map { "SkyAbove \($0) is available" } ?? "SkyAbove"
        button.toolTip = label
        button.setAccessibilityLabel(label)
        guard let plane = Bundle.module.image(forResource: "MenuBarPlane") else {
            button.image = NSImage(systemSymbolName: "airplane", accessibilityDescription: label)
            return
        }
        plane.isTemplate = true
        guard version != nil else {
            button.image = plane
            return
        }
        // The space above the right wing accommodates the dot without moving the plane.
        let image = NSImage(size: plane.size, flipped: false) { bounds in
            plane.draw(in: bounds)
            let dot = NSRect(x: bounds.maxX - 5, y: bounds.maxY - 5, width: 5, height: 5)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        button.image = image
    }

    static func makeWindow(model: AppModel, updates: AppUpdates? = nil) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: preferredSize),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "SkyAbove"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let hosting = NSHostingView(rootView: Controls(model: model, updates: updates, save: { [weak window, weak model] in
            window?.orderOut(nil)
            // Ordering out an exposed window can leave its occlusion bit set.
            model?.setPanelVisible(false)
        }))
        // The city picker can report a minimum height taller than the display.
        // Its results should scroll inside the panel, never resize the window.
        hosting.sizingOptions = []
        window.contentView = hosting
        return window
    }

    private static var leftPressCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    func windowDidResignKey(_ notification: Notification) {
        // macOS can deactivate us on mouse-down before the status button sends its action.
        // Match only that press so a cancelled click can't hide the panel on a later click.
        statusPressAtResign = nil
        if let frame = status.button?.window?.frame, NSMouseInRect(NSEvent.mouseLocation, frame, false) {
            statusPressAtResign = Self.leftPressCount
        }
    }

    @objc private func handleStatusClick(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let samePress = event?.type == .leftMouseUp && statusPressAtResign == Self.leftPressCount
        statusPressAtResign = nil
        if event?.type == .rightMouseUp || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true) {
            // Attach the native menu only for this click so a left click still toggles the panel.
            status.menu = makeStatusMenu()
            defer { status.menu = nil }
            button.performClick(nil)
            return
        }
        if window.isVisible && (window.isKeyWindow || samePress) {
            window.orderOut(nil)
            updateVisibility()
        } else { show(fromStatusItem: true) }
    }

    static func frame(in visibleFrame: CGRect) -> CGRect {
        let width = min(preferredSize.width, visibleFrame.width - 16)
        let height = min(preferredSize.height, visibleFrame.height - 16)
        return CGRect(x: (visibleFrame.midX - width / 2).rounded(),
                      y: (visibleFrame.midY - height / 2).rounded(),
                      width: width, height: height)
    }

    func show(fromStatusItem: Bool = false) {
        model.refreshLoginStatus()
        let pointer = NSEvent.mouseLocation
        // Include the very top edge when clicking the menu bar on another display.
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        if let screen {
            model.selectDisplay(for: screen)
            window.setFrame(Self.frame(in: screen.visibleFrame), display: true)
        }
        // Clicking a status item can leave the other app active.
        if fromStatusItem, let frontmost = NSWorkspace.shared.frontmostApplication, frontmost != .current {
            NSRunningApplication.current.activate(from: frontmost)
        } else {
            NSApp.activate()
        }
        window.makeKeyAndOrderFront(nil)
        // Activation can be delayed or denied. Raise once, keeping the normal window level.
        if fromStatusItem && !NSApp.isActive {
            window.orderFrontRegardless()
        }
        updateVisibility()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updateVisibility()
    }

    func windowWillClose(_ notification: Notification) {
        model.setPanelVisible(false)
    }

    private func updateVisibility() {
        model.setPanelVisible(window.isVisible && window.occlusionState.contains(.visible))
    }

    @objc private func showSettings() {
        show(fromStatusItem: true)
    }

    @objc private func toggleWallpaper() {
        model.settings.wallpaperEnabled.toggle()
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        let title = model.settings.wallpaperEnabled ? "Turn Off Wallpaper" : "Turn On Wallpaper"
        menu.addItem(withTitle: title, action: #selector(toggleWallpaper), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(Self.quitItem())
        return menu
    }

    private static func quitItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Quit SkyAbove", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.target = NSApp
        return item
    }

    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(quitItem())
        let first = NSMenuItem()
        first.submenu = app
        main.addItem(first)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let second = NSMenuItem()
        second.submenu = edit
        main.addItem(second)
        return main
    }
}
