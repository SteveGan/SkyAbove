import Combine
import Observation
import OSLog
import Sparkle

/// One updater for the lifetime of the menu bar app. Sparkle owns its preferences.
@MainActor
@Observable
final class AppUpdates: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self
    )
    @ObservationIgnored private var observers = Set<AnyCancellable>()
    @ObservationIgnored var onReminderChanged: ((String?) -> Void)?

    private(set) var canCheck = false
    private(set) var automaticChecks = false
    private(set) var automaticInstallation = false
    private(set) var availableVersion: String? {
        didSet { onReminderChanged?(availableVersion) }
    }

    func start() {
        guard observers.isEmpty else { return }
        let updater = controller.updater
        do {
            try updater.start()
        } catch {
            Logger(subsystem: "com.stevegan.SkyAbove", category: "Updates")
                .error("Could not start the updater: \(error.localizedDescription)")
            return
        }
        updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] in self?.canCheck = $0 }
            .store(in: &observers)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .sink { [weak self] in self?.automaticChecks = $0 }
            .store(in: &observers)
        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .sink { [weak self] in self?.automaticInstallation = $0 }
            .store(in: &observers)
        // Start the launch check before Sparkle schedules its next daily check
        // on the next run loop. A recent check should not skip this launch.
        if updater.automaticallyChecksForUpdates && !updater.sessionInProgress {
            updater.checkForUpdatesInBackground()
        }
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticInstallation(_ enabled: Bool) {
        controller.updater.automaticallyDownloadsUpdates = enabled
    }

    func checkForUpdates() {
        guard canCheck else { return }
        // If an alert was deferred, this brings it to the front without a second request.
        controller.checkForUpdates(nil)
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        // Routine scheduled updates use the menu bar. Give critical updates Sparkle's usual UI.
        update.isCriticalUpdate
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !state.userInitiated { availableVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
