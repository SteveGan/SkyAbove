import Foundation

/// Only the wallpaper clock pauses. Feed deadlines and report expiry use real time.
struct DesktopMotion {
    private(set) var heldAt: TimeInterval?
    private var lastSpaceSample: TimeInterval?
    private var releasedAt: TimeInterval = 0
    private var delay: TimeInterval = 0
    private var lastFollowFrame: (session: ObjectIdentifier, date: Date, time: TimeInterval)?

    /// A delayed timer leaves the camera and all symbols at their last
    /// one-second endpoint. Recover the animation clock from that instant.
    mutating func sampleFollow(_ session: ObjectIdentifier, at date: Date, mediaTime now: TimeInterval) {
        defer { lastFollowFrame = (session, date, now) }
        guard let last = lastFollowFrame, last.session == session else { return }
        let elapsed = now - last.time
        // Sleep and wall-clock changes can advance the reports much further
        // than the layer clock. Only bridge stalls seen by both clocks.
        guard elapsed >= 0, elapsed < Tracking.followContinuityWindow,
              abs(date.timeIntervalSince(last.date) - elapsed) < 0.25 else {
            delay = 0
            return
        }
        guard elapsed >= Tracking.animationInterval + 0.25 else { return }
        let stopped = last.time + Tracking.animationInterval
        let missed = lag(at: stopped) + (now - stopped)
        // A chronically slow timer cannot keep adding to the backlog.
        // Let the existing recovery continue if another hold would exceed it.
        guard missed < Tracking.followContinuityWindow else { return }
        delay = missed
        releasedAt = now
    }

    var isHeld: Bool { heldAt != nil }
    var isSwitchingSpaces: Bool { lastSpaceSample != nil }

    /// Return the time to remove from layer and camera clocks on release.
    /// A fresh sample after a stall has no continuity adjustment.
    @discardableResult
    mutating func advance(_ event: DesktopTransitionProbe.Event?, at now: TimeInterval) -> TimeInterval? {
        // A gesture already accounts for the full hold below.
        if event != nil || isHeld { lastFollowFrame = nil }
        // Every valid sample of the Dock copies confirms the same gesture.
        // Keep the first frame even if the swipe starts in Mission Control.
        if event == .spaces {
            if heldAt == nil { heldAt = now }
            lastSpaceSample = now
            return nil
        }
        guard let heldAt else {
            if event != nil && event != .endSpaces { self.heldAt = now }
            return nil
        }
        if let lastSpaceSample {
            // Losing WindowServer samples is different from a stationary swipe.
            guard event == .endSpaces || now - lastSpaceSample >= 1.25 else { return nil }
        } else {
            // Overview windows also remain present after the transition.
            guard now - heldAt >= 0.38 else { return nil }
        }
        let continuous = now - (lastSpaceSample ?? heldAt) < 2 * Tracking.animationInterval
        let elapsed = now - heldAt
        delay = continuous ? lag(at: heldAt) + elapsed : 0
        releasedAt = now
        self.heldAt = nil
        lastSpaceSample = nil
        return continuous ? elapsed : 0
    }

    // Smoothstep has zero slope at both ends and a maximum slope of 1.5.
    // Spread the remaining delay over at least three times its length so
    // even repeated gestures add at most half the normal orbital speed.
    func lag(at time: TimeInterval) -> TimeInterval {
        guard delay > 0 else { return 0 }
        let t = min(1, max(0, (time - releasedAt) / max(2, 3 * delay)))
        return delay * (1 - t * t * (3 - 2 * t))
    }

    struct RecoveryDates {
        let current: Date
        let next: Date
        fileprivate let date: Date
        fileprivate let mediaTime: TimeInterval
        fileprivate let motion: DesktopMotion

        func prediction(after seconds: TimeInterval) -> Date {
            date.addingTimeInterval(seconds - motion.lag(at: mediaTime + seconds))
        }
    }

    // The catalog scan also needs the time shown on each recovering screen.
    func displayDelay(at now: TimeInterval) -> TimeInterval {
        let displayed = heldAt ?? now
        return now - displayed + lag(at: displayed)
    }

    func recoveryDates(at date: Date, mediaTime: TimeInterval) -> RecoveryDates? {
        let remaining = lag(at: mediaTime)
        guard remaining > 0 else { return nil }
        let interval = Tracking.animationInterval
        return RecoveryDates(current: date.addingTimeInterval(-remaining),
                          next: date.addingTimeInterval(interval - lag(at: mediaTime + interval)),
                          date: date, mediaTime: mediaTime, motion: self)
    }
}
