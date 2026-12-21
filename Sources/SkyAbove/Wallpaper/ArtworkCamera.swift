import MapKit

/// Reproject stardust with the ground even when Follow holds the
/// object at the center. The transform includes any display or preview crop.
struct ArtworkCamera {
    let map: Projection
    let next: Projection
    var transform: CGAffineTransform = .identity

    /// Recover the ground position where a mark will land partway through
    /// this tick. Core Animation interpolates the two projected positions.
    func coordinate(at point: CGPoint, after seconds: Double) -> GeoPoint {
        let local = point.applying(transform.inverted())
        let t = min(1, max(0, seconds / Tracking.animationInterval))
        if t == 0 { return map.coordinate(at: local) }
        if t == 1 { return next.coordinate(at: local) }

        // Both projections are Mercator. Interpolate the old center's
        // translation and the uniform scale change as latitude changes.
        let origin = map.origin
        let end = next.project(map.center)
        let ratio = (map.mercatorRect.width / next.mercatorRect.width) * (next.size.width / map.size.width)
        let scale = 1 + t * (ratio - 1)
        let x = origin.x + (local.x - origin.x - t * (end.x - origin.x)) / scale
        let y = origin.y + (local.y - origin.y - t * (end.y - origin.y)) / scale
        return map.coordinate(at: CGPoint(x: x, y: y))
    }
}
