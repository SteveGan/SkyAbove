import Foundation

struct GeoPoint: Codable, Sendable, Hashable {
    let latitude: Double
    let longitude: Double

    static let earthRadius = 6_371.0088
    static let seattle = GeoPoint(latitude: 47.6062, longitude: -122.3321)

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    func moved(bearing: Double, kilometers: Double) -> GeoPoint {
        if kilometers == 0 { return self }
        let angle = kilometers / Self.earthRadius
        let phi = latitude * .pi / 180
        let course = bearing * .pi / 180
        let sinLat = sin(phi) * cos(angle) + cos(phi) * sin(angle) * cos(course)
        let lat = asin(max(-1, min(1, sinLat)))
        let delta = atan2(sin(course) * sin(angle) * cos(phi), cos(angle) - sin(phi) * sin(lat))
        let lon = (longitude + delta * 180 / .pi + 540).truncatingRemainder(dividingBy: 360) - 180
        return GeoPoint(latitude: lat * 180 / .pi, longitude: lon)
    }

    func distance(to point: GeoPoint) -> Double {
        let dLat = sin((point.latitude - latitude) * .pi / 360)
        let dLon = sin((point.longitude - longitude) * .pi / 360)
        let a = dLat * dLat + dLon * dLon * cos(latitude * .pi / 180) * cos(point.latitude * .pi / 180)
        return Self.earthRadius * 2 * asin(sqrt(min(1, max(0, a))))
    }
}
