import AppKit

struct DisplayLayout: Equatable {
    struct Display: Equatable {
        let id: CGDirectDisplayID
        let frame: CGRect
        let scale: CGFloat
        var physicalSize: CGSize?
        var rotation = 0.0
    }

    private let primary: Display?
    private let others: [Display]

    init(_ displays: [Display]) {
        // The first display is the fallback if the selected display disconnects.
        primary = displays.first
        others = displays.dropFirst().sorted { $0.id < $1.id }
    }

    @MainActor static var current: Self {
        Self(NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let id = number?.uint32Value ?? kCGNullDirectDisplay
            return Display(id: id, frame: screen.frame, scale: screen.backingScaleFactor,
                           physicalSize: CGDisplayScreenSize(id), rotation: CGDisplayRotation(id))
        })
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var panel: ControlPanel?
    private var power = PowerState()
    private var displayLayout: DisplayLayout?
    private var layoutChange: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
            Task {
                do {
                    try await Snapshot.run(arguments: Array(CommandLine.arguments.dropFirst(i + 1)))
                    exit(EXIT_SUCCESS)
                } catch {
                    print("Snapshot failed", error)
                    exit(EXIT_FAILURE)
                }
            }
            return
        }
        do {
            let atlas = try MapData()
            let model = AppModel(atlas: atlas)
            self.model = model
            // A bare SwiftPM executable has no application bundle to replace.
            let updates = Bundle.main.bundleURL.pathExtension == "app" ? AppUpdates() : nil
            panel = ControlPanel(model: model, updates: updates)
            watchDisplays()
            model.start()
            if !model.settings.hasChosenLocation || CommandLine.arguments.contains("--controls") {
                panel?.show()
            }
            updates?.start()
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
    }

    private func watchDisplays() {
        displayLayout = .current
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(desktopDidReturn(_:)),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Unlock may not switch users or put the display to sleep. Treat it as
        // a hint to check the desktop, never as permission to override sleep.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(desktopDidReturn(_:)), name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil, suspensionBehavior: .deliverImmediately
        )
        workspace.addObserver(self, selector: #selector(motionPreferencesChanged),
                              name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        for name in PowerState.names {
            workspace.addObserver(self, selector: #selector(powerChanged(_:)), name: name, object: nil)
        }
    }

    @objc nonisolated private func motionPreferencesChanged() {
        Task { @MainActor [weak self] in self?.model?.motionPreferencesChanged() }
    }

    @objc private func powerChanged(_ notification: Notification) {
        model?.setSleeping(power.isAsleep(after: notification.name))
    }

    @objc private func desktopDidReturn(_ notification: Notification) {
        model?.desktopDidReturn()
    }

    @objc private func screensChanged() {
        // During a dock or resolution change AppKit may briefly report no
        // screens, then several intermediate layouts. Keep the windows in place.
        guard DisplayLayout.current != displayLayout else { return }
        layoutChange?.cancel()
        layoutChange = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            guard !Task.isCancelled, let self, !NSScreen.screens.isEmpty else { return }
            let layout = DisplayLayout.current
            guard layout != displayLayout else { return }
            displayLayout = layout
            model?.resetScreens()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        layoutChange?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        model?.stop()
    }
}
