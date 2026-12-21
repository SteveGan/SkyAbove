import AppKit
import Observation

/// A temporary app host for Scripts/test-updates.sh. Uses the real Sparkle user
/// driver and its own bundle identifier, independently of SkyAbove's defaults.
@main
@MainActor
final class UpdateProbe: NSObject, NSApplicationDelegate {
    private enum Scenario: String { case disabled, unavailable, current, available }
    private let updates = AppUpdates()
    private var reminders: [String] = []

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = UpdateProbe()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let identifier = Bundle.main.bundleIdentifier,
              identifier.hasPrefix("com.stevegan.SkyAbove.tests."),
              let argument = CommandLine.arguments.last,
              let scenario = Scenario(rawValue: argument) else { exit(2) }
        if scenario == .disabled {
            UserDefaults.standard.set(false, forKey: "SUEnableAutomaticChecks")
        } else {
            // Use the bundle default. A daily scheduler alone would skip this launch.
            UserDefaults.standard.removeObject(forKey: "SUEnableAutomaticChecks")
            UserDefaults.standard.set(Date(), forKey: "SULastCheckTime")
        }
        updates.onReminderChanged = { [weak self] version in
            if let version { self?.reminders.append(version) }
        }
        updates.start()
        DispatchQueue.main.async { self.verifyLaunch(scenario) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            print("Timed out waiting for the \(scenario) launch check.")
            exit(1)
        }
    }

    private func verifyLaunch(_ scenario: Scenario) {
        let ready = withObservationTracking { updates.canCheck } onChange: {
            DispatchQueue.main.async { self.verifyLaunch(scenario) }
        }
        guard ready else { return }
        let expected = scenario == .available ? ["99.1"] : []
        guard reminders == expected, updates.availableVersion == expected.first,
              updates.automaticChecks == (scenario != .disabled), !updates.automaticInstallation,
              !NSApp.windows.contains(where: \.isVisible) else {
            print("Unexpected \(scenario) launch state. Reminders: \(reminders)")
            exit(1)
        }
        if scenario == .available {
            updates.setAutomaticInstallation(true)
            guard updates.automaticInstallation else { exit(1) }
            updates.setAutomaticChecks(false)
            guard !updates.automaticChecks, !updates.automaticInstallation else { exit(1) }
        }
        print("Verified silent launch for \(scenario) with \(reminders.count) reminders.")
        exit(0)
    }
}
