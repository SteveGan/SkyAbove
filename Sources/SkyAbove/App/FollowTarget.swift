import Foundation

/// Use the same namespaced airframe / catalog ID as the icon. Callsigns can
/// change and unrelated satellites can have identical display names.
struct FollowTarget: Identifiable, Hashable {
    let id: String
    let label: String
    let kind: Marker.Kind
    var rawID: String { String(id.dropFirst()) }

    init(_ marker: Marker) {
        id = marker.id
        label = marker.label
        kind = marker.kind
    }

    init(flight: Flight) {
        id = "a" + flight.id
        label = flight.label
        kind = .aircraft
    }

    init(satellite: Satellite) {
        id = "s" + satellite.id
        label = satellite.label
        kind = .satellite
    }

    func sample(at date: Date, animated: Bool, flights: [Flight], satellites: [Satellite],
                recoveryDates: DesktopMotion.RecoveryDates? = nil) -> FollowCamera? {
        let key = rawID
        let position: (Date, Date?) -> GeoPoint?
        switch kind {
        case .aircraft:
            guard let flight = flights.first(where: { $0.id == key }) else { return nil }
            position = flight.position(at:displaying:)
        case .satellite:
            guard let satellite = satellites.first(where: { $0.id == key }) else { return nil }
            position = satellite.position(at:displaying:)
        }
        let recovery = animated ? recoveryDates : nil
        guard let point = position(date, recovery?.current), point.isValid else { return nil }
        let next = animated ? position(date.addingTimeInterval(Tracking.animationInterval), recovery?.next) : nil
        // FollowCamera interpolates in elapsed real seconds, even as the
        // two geographical endpoints advance on the recovery clock.
        return FollowCamera(center: point, next: next ?? point, date: date)
    }
}
