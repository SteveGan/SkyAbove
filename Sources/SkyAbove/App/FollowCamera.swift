import Foundation

struct FollowCamera {
    let center: GeoPoint
    let next: GeoPoint
    let date: Date

    /// A new report can arrive partway through a pan. Start at the center
    /// already on screen, then apply the same correction as a free aircraft.
    func continuing(from previous: Self, in map: Projection, aircraft: Bool, recovering: Bool = false) -> Self {
        let elapsed = date.timeIntervalSince(previous.date)
        guard elapsed >= 0, elapsed < (recovering ? Tracking.followContinuityWindow : 2 * Tracking.animationInterval)
        else { return self }
        let shown = previous.stopped(at: date).center
        guard shown != center else { return self }
        // An orbit is continuous. A late tick can catch up by the next sample.
        guard aircraft else { return Self(center: shown, next: next, date: date) }
        let start = map.project(shown)
        guard hypot(start.x - map.origin.x, start.y - map.origin.y) < Tracking.positionResetDistance else {
            return self
        }
        let end = Tracking.correctedFlight(from: start, current: map.origin,
                                           predicted: map.project(next), duration: Tracking.animationInterval)
        return Self(center: shown, next: map.coordinate(at: end), date: date)
    }

    /// The other traffic kept moving while the target was missing. Close
    /// the camera offset over several ticks without rewinding that traffic.
    func approaching(from shown: GeoPoint, in map: Projection, remaining: TimeInterval) -> Self {
        let offset = map.project(shown)
        let predicted = map.project(next)
        let fraction = max(0, 1 - Tracking.animationInterval / remaining)
        let end = CGPoint(x: predicted.x + (offset.x - map.origin.x) * fraction,
                          y: predicted.y + (offset.y - map.origin.y) * fraction)
        return Self(center: shown, next: fraction == 0 ? next : map.coordinate(at: end), date: date)
    }

    // If the feed disappears between ticks, keep the position reached on
    // screen. Never extrapolate past the end of the last scheduled move.
    func stopped(at now: Date) -> Self {
        guard center != next else { return self }
        let t = min(1, max(0, now.timeIntervalSince(date) / Tracking.animationInterval))
        if t == 1 { return Self(center: next, next: next, date: now) }
        let delta = (next.longitude - center.longitude).remainder(dividingBy: 360)
        let point = GeoPoint(latitude: center.latitude + t * (next.latitude - center.latitude),
                             longitude: (center.longitude + delta * t).remainder(dividingBy: 360))
        return Self(center: point, next: point, date: now)
    }
}
