import AppKit

/// One wake event can precede the other kinds of wake (e.g. background wake).
struct PowerState {
    private var pending = Set<Notification.Name>()

    private static let pairs = [
        NSWorkspace.didWakeNotification: NSWorkspace.willSleepNotification,
        NSWorkspace.screensDidWakeNotification: NSWorkspace.screensDidSleepNotification,
        NSWorkspace.sessionDidBecomeActiveNotification: NSWorkspace.sessionDidResignActiveNotification
    ]

    static var names: [Notification.Name] { Array(pairs.keys) + Array(pairs.values) }

    mutating func isAsleep(after event: Notification.Name) -> Bool {
        if let sleep = Self.pairs[event] {
            pending.remove(sleep)
        } else if Self.pairs.values.contains(event) {
            pending.insert(event)
        }
        return !pending.isEmpty
    }
}
