import Foundation

/// A single display's search area, in kilometers. Keep the first screen's
/// place in the polling order when another one needs a larger radius.
struct TrackingRegion: Hashable, Sendable {
    let center: GeoPoint
    let radius: Double

    static func coalesced(_ regions: [Self], roundingCenters: Bool) -> [Self] {
        var result = [Self]()
        for region in regions {
            let point = region.center
            let center = roundingCenters
                ? GeoPoint(latitude: point.latitude.rounded(), longitude: point.longitude.rounded())
                : point
            if let i = result.firstIndex(where: { $0.center == center }) {
                if result[i].radius < region.radius {
                    result[i] = Self(center: center, radius: region.radius)
                }
            } else {
                result.append(Self(center: center, radius: region.radius))
            }
        }
        return result
    }
}
