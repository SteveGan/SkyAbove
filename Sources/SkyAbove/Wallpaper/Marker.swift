import Foundation

// Keep report expiry on the live clock, even when icons and the camera
// are sampling an earlier point on the track after a desktop transition.
extension Flight {
    func position(at date: Date, displaying sample: Date?) -> GeoPoint? {
        guard let sample else { return position(at: date) }
        guard date.timeIntervalSince(observedAt) <= Self.lifetime else { return nil }
        return position(at: sample)
    }
}

extension Satellite {
    func position(at date: Date, displaying sample: Date?) -> GeoPoint? {
        guard let sample else { return position(at: date) }
        guard abs(date.timeIntervalSince(epoch)) <= Self.maximumAge else { return nil }
        return position(at: sample)
    }
}

/// One time sample in desktop points. The sprite faces up before rotation.
struct Marker {
    enum Kind: Hashable {
        case aircraft, satellite

        func depth(subscribed: Bool) -> CGFloat {
            (subscribed ? 2 : 0) + (self == .satellite ? 1 : 0)
        }
    }
    enum Icon: CaseIterable {
        case airliner, lightPlane, helicopter, satellite, iss, starlink

        var kind: Kind {
            switch self {
            case .airliner, .lightPlane, .helicopter: .aircraft
            case .satellite, .iss, .starlink: .satellite
            }
        }
    }
    let id: String
    let label: String
    private(set) var hoverDetails: Flight.HoverLabel
    var hoverLabel: String { hoverDetails.text }
    var subscriptionLabel: String?
    let icon: Icon
    var kind: Kind { icon.kind }
    private(set) var point: CGPoint
    private(set) var destination: CGPoint
    // Reconstruct a few seconds of stardust on a fresh canvas or still export.
    // The heading samples are in the current projection even during Follow.
    private(set) var groundVelocity: CGVector
    let duration: TimeInterval
    let rotation: Double
    let cameraScale: Double?
    var usesCameraMotion: Bool { cameraScale != nil }
    private(set) var centering = false
    // For an unpinned aircraft, keep both endpoints in the initial projection
    // as well as the destination in the moving view.
    private var groundDestination: CGPoint?
    // Defer the full pass until desktop hover is confirmed.
    private(set) var groundTrack: SatelliteTrack.Builder?

    private static let flightHistory = 180.0
    private static let satelliteHistory = 10.0

    // The feeds cover a wider area than the display. Only compute the other
    // orbit or flight samples once the current position passes clipping.
    init?(id: String, label: String, kind: Kind, current: GeoPoint?, previous: @autoclosure () -> GeoPoint?,
          map: Projection, duration: TimeInterval = 0, predicted: @autoclosure () -> GeoPoint? = nil,
          aircraftShape: AircraftShape = .unknown, stationaryHeading: Double = 0, continuing: Set<String> = [],
          nextMap: Projection? = nil, focusedID: String? = nil, focus: CGPoint? = nil, centering: Bool = false) {
        guard let current else { return nil }
        self.id = (kind == .aircraft ? "a" : "s") + id
        let pin = self.id == focusedID ? (focus ?? map.origin) : nil
        let projected = nextMap != nil && current == map.center ? map.origin : map.project(current)
        self.centering = centering
        // The selected icon travels with its neighbors on the first pan.
        // It reaches the anchor exactly, even after a mid-pan report.
        let p = centering ? projected : (pin ?? projected)
        // A retained icon can still be crossing the edge, especially when
        // the satellite's next one-second endpoint is already off the map.
        guard pin != nil || map.bounds.contains(p) || continuing.contains(self.id), let previous = previous() else { return nil }
        let old = previous == current ? projected : map.project(previous)
        let dx = projected.x - old.x
        let dy = projected.y - old.y
        let history = kind == .aircraft ? Self.flightHistory : Self.satelliteHistory
        groundVelocity = CGVector(dx: dx / history, dy: dy / history)
        self.label = label
        self.hoverDetails = .text(label)
        icon = switch (kind, aircraftShape) {
        case (.satellite, _) where id == Satellite.issID: .iss
        case (.satellite, _) where label.hasPrefix(Satellite.starlinkPrefix): .starlink
        case (.satellite, _): .satellite
        case (.aircraft, .small): .lightPlane
        case (.aircraft, .helicopter): .helicopter
        case (.aircraft, .large), (.aircraft, .unknown): .airliner
        }
        self.point = p
        cameraScale = nextMap?.pointsPerKM
        if let pin {
            destination = pin
        } else if let nextMap, duration > 0 {
            // Compute heading in the original projection, but move each object
            // with the camera. An expiring report contributes no further travel.
            let end = predicted() ?? current
            destination = end == nextMap.center ? nextMap.origin : nextMap.project(end)
            if kind == .aircraft { groundDestination = map.project(end) }
        } else {
            destination = predicted().map(map.project) ?? p
            if kind == .aircraft { groundDestination = destination }
        }
        self.duration = duration
        // A hovering helicopter has no projected displacement to infer its heading from.
        rotation = projected == old ? -stationaryHeading * .pi / 180 : atan2(-dx, dy)
    }

    func transformed(by transform: CGAffineTransform) -> Marker {
        var copy = self
        copy.point = point.applying(transform)
        copy.destination = destination.applying(transform)
        copy.groundDestination = groundDestination?.applying(transform)
        let v = groundVelocity
        copy.groundVelocity = CGVector(dx: transform.a * v.dx + transform.c * v.dy,
                                       dy: transform.b * v.dx + transform.d * v.dy)
        copy.groundTrack = nil
        return copy
    }

    /// Apply only the ground correction to the camera-relative destination.
    func correctedDestination(from displayed: CGPoint) -> CGPoint {
        guard let groundDestination, duration > 0, displayed != point else { return destination }
        let corrected = Tracking.correctedFlight(from: displayed, current: point,
                                                 predicted: groundDestination, duration: duration)
        guard usesCameraMotion else { return corrected }
        return CGPoint(x: destination.x + (corrected.x - groundDestination.x),
                       y: destination.y + (corrected.y - groundDestination.y))
    }

    static func samples(at date: Date, map: Projection, flights: [Flight], satellites: [Satellite],
                        animated: Bool = false, units: DisplayUnits = .metric,
                        subscriptions: [TrafficSubscription] = [], continuing: Set<String> = [],
                        restoring: Bool = false, nextMap: Projection? = nil,
                        focusedID: String? = nil, focus: CGPoint? = nil, centering: Bool = false,
                        recoveryDates: DesktopMotion.RecoveryDates? = nil) -> [Marker] {
        let matcher = SubscriptionMatcher(subscriptions)
        let interval = animated ? Tracking.animationInterval : 0
        let recovery = animated ? recoveryDates : nil
        let headingDate = (recovery?.current ?? date).addingTimeInterval(-flightHistory)
        let planes = flights.compactMap { f -> Marker? in
            guard let current = f.position(at: date, displaying: recovery?.current) else { return nil }
            let remaining = Flight.lifetime - date.timeIntervalSince(f.observedAt)
            let lookAhead = animated ? min(Tracking.flightLookAhead, max(0, remaining)) : 0
            let duration = nextMap == nil ? lookAhead : interval
            func prediction() -> GeoPoint? {
                guard duration > 0 else { return nil }
                return f.position(at: date.addingTimeInterval(duration), displaying: recovery?.prediction(after: duration))
            }
            // A long hold can put the heading sample before the report's
            // projection range. Keep its reported heading in that case.
            let fallback = recovery == nil ? nil : current
            guard var marker = Marker(id: f.id, label: f.label, kind: .aircraft, current: current,
                                      previous: f.position(at: headingDate) ?? fallback,
                                      map: map, duration: duration, predicted: prediction(),
                                      aircraftShape: f.shape, stationaryHeading: f.heading,
                                      continuing: continuing, nextMap: nextMap,
                                      focusedID: focusedID, focus: focus, centering: centering) else { return nil }
            marker.hoverDetails = f.hoverDetails(for: units)
            marker.subscriptionLabel = matcher.label(for: f)
            return marker
        }
        let nextDate = date.addingTimeInterval(interval)
        let orbitDate = recovery?.next ?? nextDate
        // During catch-up the next endpoint alone can be far enough away
        // to trigger a position reset even though the start is continuous.
        let sampleBoth = recovery != nil || restoring || nextMap != nil
        let liveStart = sampleBoth ? date : nextDate
        let previousDate = (recovery?.current ?? liveStart).addingTimeInterval(-satelliteHistory)
        let orbits = satellites.compactMap { satellite -> Marker? in
            guard var marker = Marker(id: satellite.id, label: satellite.label, kind: .satellite,
                                      current: satellite.position(at: liveStart, displaying: recovery?.current),
                                      previous: satellite.position(at: previousDate),
                                      map: map, duration: interval,
                                      predicted: sampleBoth && animated
                                          ? satellite.position(at: nextDate, displaying: recovery?.next) : nil,
                                      continuing: continuing, nextMap: nextMap,
                                      focusedID: focusedID, focus: focus, centering: centering) else { return nil }
            marker.subscriptionLabel = matcher.label(for: satellite)
            marker.groundTrack = { [usesCameraMotion = marker.usesCameraMotion] motion in
                SatelliteTrack(satellite: satellite, map: map, endDate: orbitDate, motion: motion,
                               usesCameraMotion: usesCameraMotion)
            }
            return marker
        }
        guard !planes.isEmpty else { return orbits }
        guard !orbits.isEmpty else { return planes }
        // Alternate sources when laying out captions for nearby objects.
        var results: [Marker] = []
        results.reserveCapacity(planes.count + orbits.count)
        for index in 0..<max(planes.count, orbits.count) {
            if index < orbits.count { results.append(orbits[index]) }
            if index < planes.count { results.append(planes[index]) }
        }
        return results
    }
}
