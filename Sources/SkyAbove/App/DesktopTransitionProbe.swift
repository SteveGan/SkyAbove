import AppKit

/// The system can replace the live desktop with a stationary image before
/// AppKit reports occlusion. Use observed window arrangements only as
/// transition hints and leave the tracking lifecycle to the app.
@MainActor
final class DesktopTransitionProbe {
    enum Event: Equatable { case spaces, overview, showDesktop, endSpaces, endShowDesktop }
    typealias Change = (frame: CGRect, event: Event)

    private struct Screen {
        let frame: CGRect
        var dockCopies = 0
        var switching: Bool { dockCopies >= 2 }
        var overview = false
        var icons = false
        var showDesktop = false
        var sample: CGWindowID?
        var wasAtEdge = false
        var returning = false

        // Show Desktop leaves a thin strip of each ordinary window on screen.
        // Only the same window moving back in is an early signal. Waiting for
        // WindowManager's overlay to disappear would be too late.
        mutating func observe(_ bounds: CGRect) -> Bool {
            let visible = bounds.intersection(frame)
            guard !visible.isEmpty, !returning else { return false }
            let depth = min(visible.width, visible.height)
            if (1...16).contains(depth) { wasAtEdge = true }
            guard wasAtEdge && depth >= 32 else { return false }
            returning = true
            sample = nil
            return true
        }

        mutating func findSample(in windows: [NSDictionary], previous: Screen?) {
            guard showDesktop else { return }
            if previous?.returning == true {
                returning = true
                return
            }
            // Prefer the largest visible portion at entry. Keep the same ID
            // through changes in window order and discard a missing sample.
            var best: CGRect?
            var area: CGFloat = 0
            for window in windows {
                guard window[kCGWindowLayer] as? CGWindowLevel == 0,
                      let id = window[kCGWindowNumber] as? CGWindowID,
                      let bounds = DesktopTransitionProbe.bounds(of: window),
                      min(bounds.width, bounds.height) >= 32 else { continue }
                let visible = frame.intersection(bounds)
                guard !visible.isEmpty else { continue }
                if id == previous?.sample {
                    sample = id
                    wasAtEdge = previous?.wasAtEdge == true
                    best = bounds
                    break
                }
                if visible.width * visible.height > area {
                    sample = id
                    area = visible.width * visible.height
                    best = bounds
                }
            }
            if let best { _ = observe(best) }
        }

        func change(from old: Screen) -> Event? {
            if switching != old.switching { return switching ? .spaces : .endSpaces }
            // Finder's desktop icons reappear near the start of the return
            // animation, while the overview window is still on screen.
            if overview && (!old.overview || (icons && !old.icons)) { return .overview }
            if showDesktop && !old.showDesktop { return .showDesktop }
            if returning && !old.returning { return .endShowDesktop }
            return nil
        }
    }

    private var previous = [Screen]()
    private var lastNumbers = [CGWindowID]()
    private var missingSample = false

    // A stationary swipe can leave the same copies in place for many polls.
    // A failed query neither confirms the hold nor ends the previous gesture.
    var switchingFrames: [CGRect] {
        guard !missingSample else { return [] }
        return previous.compactMap { $0.switching ? $0.frame : nil }
    }

    /// A nil frame denotes one camera spanning all displays. If its switches
    /// overlap, keep that camera still until the last display has settled.
    func event(for frame: CGRect?, continuingSwipe: Bool, changes: [Change]) -> Event? {
        if continuingSwipe && switchingFrames.contains(where: { frame == nil || frame == $0 }) {
            return .spaces
        }
        if let frame { return changes.first { $0.frame == frame }?.event }
        if changes.contains(where: { $0.event == .spaces }) { return .spaces }
        if changes.contains(where: { $0.event == .endSpaces }) { return .endSpaces }
        return changes.first?.event
    }

    // Keep WindowServer IPC off the main actor. Desktop shortcuts and
    // gestures need not immediately reset the session's idle timer.
    @concurrent
    static func windows() async -> sending [NSDictionary] {
        CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [NSDictionary] ?? []
    }

    func poll(_ windows: [NSDictionary]) -> [Change] {
        // AppKit's windowNumbers omits the Dock's copies. Only inspect the
        // geometry and owners when the Quartz list changes, except for the
        // one moving window per display during Show Desktop.
        missingSample = windows.isEmpty
        guard !missingSample else { return [] }
        if windows.count == lastNumbers.count,
           windows.indices.allSatisfy({ windows[$0][kCGWindowNumber] as? CGWindowID == lastNumbers[$0] }) {
            return checkSamples { id in
                windows.first { $0[kCGWindowNumber] as? CGWindowID == id }.flatMap(Self.bounds)
            }
        }
        let frames = NSScreen.screens.compactMap { screen -> CGRect? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return CGDisplayBounds(id.uint32Value)
        }
        return changes(windows: windows, frames: frames) {
            NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
        }
    }

    private nonisolated static func bounds(of window: NSDictionary) -> CGRect? {
        guard let bounds = window[kCGWindowBounds] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    func checkSamples(bounds: (CGWindowID) -> CGRect?) -> [Change] {
        var result = [Change]()
        for index in previous.indices {
            guard let id = previous[index].sample, let frame = bounds(id),
                  previous[index].observe(frame) else { continue }
            result.append((previous[index].frame, .endShowDesktop))
        }
        return result
    }

    // Both CGDisplayBounds and kCGWindowBounds use the global upper-left origin.
    func changes(windows: [NSDictionary], frames: [CGRect], bundleID: (pid_t) -> String?) -> [Change] {
        var screens = [Screen]()
        for frame in frames where !frame.isEmpty && !screens.contains(where: { $0.frame == frame }) {
            screens.append(Screen(frame: frame))
        }
        let desktop = CGWindowLevelForKey(.desktopWindow) + 1
        let icons = CGWindowLevelForKey(.desktopIconWindow)
        for window in windows {
            guard let level = window[kCGWindowLayer] as? CGWindowLevel,
                  level == desktop || level == icons || level == 19 || level == 18,
                  let frame = Self.bounds(of: window),
                  let pid = window[kCGWindowOwnerPID] as? pid_t else { continue }
            let owner = bundleID(pid)
            if level == desktop && owner == "com.apple.dock" {
                // During horizontal swipes even the nearest copy can be
                // several screen widths away. Its size and row stay fixed.
                for index in screens.indices where screens[index].frame.size == frame.size &&
                    screens[index].frame.minY == frame.minY {
                    screens[index].dockCopies += 1
                }
                continue
            }
            guard let index = screens.firstIndex(where: { $0.frame == frame }) else { continue }
            switch (level, owner) {
            case (icons, "com.apple.finder"): screens[index].icons = true
            case (19, "com.apple.WindowManager"): screens[index].overview = true
            case (18, "com.apple.WindowManager"): screens[index].showDesktop = true
            default: break
            }
        }
        var result = [Change]()
        for index in screens.indices {
            let frame = screens[index].frame
            let old = previous.first(where: { $0.frame == frame })
            screens[index].findSample(in: windows, previous: old)
            if let old, let event = screens[index].change(from: old) {
                result.append((frame, event))
            }
        }
        previous = screens
        lastNumbers = windows.compactMap { $0[kCGWindowNumber] as? CGWindowID }
        missingSample = false
        return result
    }
}
