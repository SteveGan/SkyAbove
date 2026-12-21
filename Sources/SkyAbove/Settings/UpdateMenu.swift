import SwiftUI

struct UpdateMenu: View {
    let updates: AppUpdates

    private var currentVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "SkyAbove \(version) (\(build))"
    }

    var body: some View {
        Text(currentVersion)
        Button(updates.availableVersion == nil ? "Check for Updates…" : "Review Update…",
               action: updates.checkForUpdates)
            .disabled(!updates.canCheck)
        Divider()
        Toggle("Automatically check for updates", isOn: Binding(
            get: { updates.automaticChecks }, set: updates.setAutomaticChecks
        ))
        Toggle("Automatically install updates", isOn: Binding(
            get: { updates.automaticInstallation }, set: updates.setAutomaticInstallation
        ))
        .disabled(!updates.automaticChecks)
    }
}
