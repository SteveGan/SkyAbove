import Foundation

/// Compile once when a rule is entered or restored, never during map updates.
struct SubscriptionPattern: Hashable, Sendable {
    private let expression: NSRegularExpression

    init?(_ source: String) {
        guard !source.allSatisfy(\.isWhitespace), !source.contains(where: \.isNewline),
              let regex = try? NSRegularExpression(pattern: source, options: .caseInsensitive) else { return nil }
        expression = regex
    }

    func matches(_ text: String) -> Bool {
        let range = NSRange(location: 0, length: text.utf16.count)
        var found = false
        // Progress also fires between candidate start positions. Let normal
        // substring searches finish, but bound backtracking on the UI thread.
        let deadline = ContinuousClock.now + .milliseconds(1)
        expression.enumerateMatches(in: text, options: .reportProgress, range: range) { result, flags, stop in
            if result != nil {
                found = true
                stop.pointee = true
            } else if flags.contains(.progress), ContinuousClock.now >= deadline {
                stop.pointee = true
            }
        }
        return found
    }
}
