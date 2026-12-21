import SwiftUI

struct WatchlistFollowPicker: View {
    let model: AppModel
    let item: TrafficSubscription
    let follow: (FollowCandidate) throws -> Void
    @State private var matches: [FollowCandidate]?
    @State private var message: String?
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Follow \(item.value)")
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(item.value)
                Spacer()
                if matches != nil {
                    Button("Refresh") { attempt += 1 }
                        .settingsButton()
                }
            }
            if let message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let matches {
                if !matches.isEmpty {
                    Text("Choose a match to follow.")
                        .foregroundStyle(.secondary)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matches) { match in
                                Button { select(match) } label: {
                                    FollowChoiceLabel(target: match.target, selected: model.followTarget?.id == match.id)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                        .background(.quinary, in: .rect(cornerRadius: SettingsLayout.groupRadius))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                ProgressView("Searching…")
                    .controlSize(.small)
            }
        }
        .task(id: attempt) { await search() }
    }

    private var noMatches: String {
        if item.kind == .satellite { return "No matching satellites in the current catalog." }
        if item.isRegex { return "No loaded flights match this pattern." }
        return "No live position is available for this call sign."
    }

    private func search() async {
        matches = nil
        message = nil
        do {
            let results = try await model.watchlistMatches(item)
            guard !Task.isCancelled else { return }
            matches = results
            if results.isEmpty {
                message = noMatches
            } else if !item.isRegex, results.count == 1, let match = results.first {
                try follow(match)
            }
        } catch {
            guard !Task.isCancelled else { return }
            matches = []
            message = error.localizedDescription
        }
    }

    private func select(_ match: FollowCandidate) {
        do { try follow(match) }
        catch { message = error.localizedDescription }
    }
}
