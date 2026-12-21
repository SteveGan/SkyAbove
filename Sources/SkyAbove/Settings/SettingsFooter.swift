import SwiftUI

struct SettingsFooter: View {
    let updates: AppUpdates?
    let save: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                credits
                Spacer()
                actions
            }
            VStack(spacing: 10) {
                credits
                actions
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, SettingsLayout.margin)
        .padding(.vertical, 14)
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text("Data from")
                Link("adsb.fi", destination: URL(string: "https://adsb.fi/")!)
                    .foregroundStyle(.tint)
                    .help("Flight data from adsb.fi")
                Text("and")
                Link("CelesTrak", destination: URL(string: "https://celestrak.org/")!)
                    .foregroundStyle(.tint)
                    .help("U.S. Space Command orbital data via Space-Track.org and CelesTrak")
            }
            Text("Personal, non-commercial use only")
                .font(.caption)
                .help("Positions are estimates. Never use SkyAbove for navigation or safety decisions.")
        }
        .font(.callout)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private var actions: some View {
        HStack {
            if let updates, let version = updates.availableVersion {
                Button(action: updates.checkForUpdates) {
                    ViewThatFits(in: .horizontal) {
                        Label("Update to \(version)…", systemImage: "arrow.down.circle.fill")
                            .fixedSize()
                        Text("Update…")
                    }
                    .foregroundStyle(.tint)
                }
                .settingsButton()
                .disabled(!updates.canCheck)
                .accessibilityLabel("Update to \(version)")
                .help("Review the update to SkyAbove \(version).")
            }
            Button("Quit SkyAbove") {
                NSApp.terminate(nil)
            }
            .controlSize(.large)
            .settingsButton()
            .help("Quit SkyAbove (⌘Q)")
            Button("Save", action: save)
                .controlSize(.large)
                .settingsButton(prominent: true)
                .keyboardShortcut(.defaultAction)
        }
    }
}
