import AppKit

/// Listen for the first movement while idle. During continuous movement or a
/// timed interaction, switch to bounded sampling so a high-rate mouse can't
/// drive a hit test or window lookup on every hardware event.
@MainActor
final class HoverSampler {
    static let interval: TimeInterval = 0.040
    private var global: Any?
    private var local: Any?
    private var task: Task<Void, Never>?
    private var sample: ((CGPoint) -> TimeInterval?)?
    private var previous: CGPoint?
    private let pointer: () -> CGPoint

    init(pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.pointer = pointer
    }

    var isRunning: Bool { sample != nil }
    var isWaitingForMovement: Bool { global != nil && task == nil }

    func start(_ sample: @escaping (CGPoint) -> TimeInterval?) {
        guard !isRunning else { return }
        self.sample = sample
        tick()
    }

    func stop() {
        task?.cancel()
        task = nil
        removeMonitors()
        previous = nil
        sample = nil
    }

    private func tick() {
        guard let sample else { return }
        let point = pointer()
        let moved = previous != nil && point != previous
        previous = point
        let deadline = sample(point)
        if !moved, deadline == nil, listenForMovement() { return }
        let delay = min(Self.interval, deadline ?? Self.interval)
        task = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(3)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.task = nil
            self?.tick()
        }
    }

    private func listenForMovement() -> Bool {
        // The global monitor excludes events delivered to our own controls.
        // Never observe keyboard input, clicks or scroll events.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.pointerMoved()
        }
        guard global != nil else { return false }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.pointerMoved()
            return event
        }
        guard local != nil else {
            removeMonitors()
            return false
        }
        return true
    }

    func pointerMoved() {
        guard isWaitingForMovement else { return }
        // Unregister outside the AppKit callback. Coalesce events already queued.
        task = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            removeMonitors()
            task = nil
            tick()
        }
    }

    private func removeMonitors() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
    }

    isolated deinit { stop() }
}
