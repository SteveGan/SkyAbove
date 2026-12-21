import CoreLocation
import Foundation
import OSLog

@MainActor
protocol LocationManaging: AnyObject {
    var delegate: (any CLLocationManagerDelegate)? { get set }
    var authorizationStatus: CLAuthorizationStatus { get }
    var location: CLLocation? { get }
    var desiredAccuracy: CLLocationAccuracy { get set }
    var distanceFilter: CLLocationDistance { get set }
    func requestWhenInUseAuthorization()
    func requestLocation()
    func startUpdatingLocation()
    func stopUpdatingLocation()
}

extension CLLocationManager: LocationManaging {}

// Core Location delivers callbacks on the run loop where the manager was created (main).
@MainActor
final class LocationSource: NSObject, @preconcurrency CLLocationManagerDelegate {
    private enum Phase { case stopped, ready, asking, initial, following, denied }
    private var phase = Phase.stopped
    private let manager: any LocationManaging
    private var lastFix: CLLocation?
    private let log = Logger(subsystem: "com.stevegan.SkyAbove", category: "Location")

    enum Update {
        case locating
        case fix(GeoPoint)
        case unavailable
        case denied
    }

    var onChange: ((Update) -> Void)?
    var awaitingPermission: Bool { phase == .asking }

    init(manager: any LocationManaging = CLLocationManager()) {
        self.manager = manager
        super.init()
        manager.delegate = self
    }

    func follow(_ active: Bool) {
        // A manual retry must finish any previous session before requestLocation().
        if phase == .initial || phase == .following { manager.stopUpdatingLocation() }
        phase = active ? .ready : .stopped
        if active { checkAccess() }
    }

    private func checkAccess() {
        guard phase != .stopped else { return }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            denyAccess()
        case .notDetermined:
            guard phase != .asking else { return }
            if phase == .initial || phase == .following { manager.stopUpdatingLocation() }
            phase = .asking
            lastFix = nil
            onChange?(.locating)
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways:
            // The initial authorization callback can arrive after the first request.
            guard phase != .initial, phase != .following else { return }
            phase = .initial
            lastFix = [manager.location, lastFix].compactMap { $0 }.filter(Self.usable)
                .max(by: { $0.timestamp < $1.timestamp })
            if let recent = lastFix {
                publish(recent)
                log.notice("Using a recent cached location")
            } else {
                onChange?(.locating)
            }
            // Starting continuous updates here would cancel the one-shot request.
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.distanceFilter = kCLDistanceFilterNone
            log.notice("Requesting initial location")
            manager.requestLocation()
        @unknown default:
            denyAccess()
        }
    }

    private func denyAccess() {
        guard phase != .denied else { return }
        phase = .denied
        manager.stopUpdatingLocation()
        lastFix = nil
        onChange?(.denied)
    }

    private func startTracking() {
        guard phase == .initial else { return }
        phase = .following
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        // A failed one-shot must not suppress the first usable update on a stationary Mac.
        manager.distanceFilter = lastFix == nil ? kCLDistanceFilterNone : 5_000
        manager.startUpdatingLocation()
    }

    private static func usable(_ value: CLLocation) -> Bool {
        value.horizontalAccuracy >= 0 && (0..<600).contains(-value.timestamp.timeIntervalSinceNow) &&
            CLLocationCoordinate2DIsValid(value.coordinate)
    }

    private func publish(_ value: CLLocation) {
        if phase == .following, lastFix == nil { manager.distanceFilter = 5_000 }
        lastFix = value
        onChange?(.fix(GeoPoint(latitude: value.coordinate.latitude, longitude: value.coordinate.longitude)))
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        checkAccess()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard phase == .initial || phase == .following else { return }
        if let value = locations.last(where: Self.usable), value.timestamp >= (lastFix?.timestamp ?? .distantPast) {
            if phase == .initial { log.notice("Received initial location") }
            publish(value)
        }
        // Even an unusable one-shot result ends the request. Keep listening for a fix.
        startTracking()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard phase == .initial || phase == .following else { return }
        if (error as? CLError)?.code == .denied {
            denyAccess()
        } else {
            onChange?(.unavailable)
            startTracking()
        }
    }
}
