import Foundation

struct Satellite: Identifiable, Sendable {
    /// NORAD catalog number. Keep as a string so IDs can grow beyond five digits.
    let id: String
    let label: String
    let epoch: Date
    let orbit: NearEarthOrbit

    static let issID = "25544"
    static let starlinkPrefix = "STARLINK-"
    static let maximumAge: TimeInterval = 72 * 60 * 60

    func position(at date: Date) -> GeoPoint? {
        position(at: date, siderealAngle: Self.siderealAngle(at: date))
    }

    private func position(at date: Date, siderealAngle: Double, near area: NearEarthOrbit.SearchArea? = nil) -> GeoPoint? {
        let elapsed = date.timeIntervalSince(epoch)
        guard abs(elapsed) <= Self.maximumAge else { return nil }
        return orbit.subpoint(minutes: elapsed / 60, siderealAngle: siderealAngle, near: area)
    }

    /// Rebuild the working set periodically with enough padding for objects entering
    /// the viewport. Only the small returned array needs propagation each frame.
    static func nearby(in catalog: [Satellite], center: GeoPoint, radiusKM: Double, at date: Date) -> [Satellite] {
        let angle = siderealAngle(at: date)
        let area = NearEarthOrbit.SearchArea(center: center, radiusKM: radiusKM, siderealAngle: angle)
        let latitudeSpan = radiusKM / 111
        let visible = catalog.filter { satellite in
            guard let point = satellite.position(at: date, siderealAngle: angle, near: area),
                  abs(center.latitude - point.latitude) <= latitudeSpan else { return false }
            return center.distance(to: point) <= radiusKM
        }
        return visible.sorted { $0.priority < $1.priority }
    }

    var priority: Int {
        switch id {
        case Self.issID: 0
        case "48274", "20580": 1 // Tiangong and Hubble
        default: label.hasPrefix(Self.starlinkPrefix) || label.hasPrefix("ONEWEB-") ? 3 : 2
        }
    }

    // Greenwich mean sidereal angle. UTC approximates UT1 for a wallpaper.
    private static func siderealAngle(at date: Date) -> Double {
        let t = (date.timeIntervalSince1970 - 946_728_000) / (86_400 * 36_525)
        let seconds = 67_310.54841 + t * (3_164_400_184.812866 + t * (0.093104 - t * 6.2e-6))
        return seconds.remainder(dividingBy: 86_400) * .pi / 43_200
    }
}
