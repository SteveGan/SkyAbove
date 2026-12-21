import Foundation
import MapKit

/// The MapKit viewport, with y increasing upwards in shared map coordinates.
struct Projection: Sendable {
    let center: GeoPoint
    let size: CGSize
    /// Requested image size in logical points. It can differ from the
    /// footprint in a physical span, but must keep its aspect ratio.
    let snapshotSize: CGSize
    /// Nominal scale at the anchor's latitude, shared by all its viewports.
    let pointsPerKM: Double
    let radius: Double
    /// The exact snapshot extent in MapKit units. Its x range may cross ±180°.
    let mercatorRect: MKMapRect

    init?(mercatorCenter center: GeoPoint, size: CGSize, span: Double) {
        let frame = CGRect(origin: .zero, size: size)
        self.init(spanning: center, anchor: frame, viewport: frame, span: span)
    }

    init?(spanning anchorCenter: GeoPoint, anchor: CGRect, viewport: CGRect, span: Double,
          snapshotScale: CGFloat = 1) {
        guard anchorCenter.isValid, abs(anchorCenter.latitude) < 85,
              anchor.size.width > 0, anchor.size.height > 0,
              viewport.size.width > 0, viewport.size.height > 0,
              span.isFinite, span > 0 else { return nil }
        size = viewport.size
        snapshotSize = CGSize(width: size.width * snapshotScale, height: size.height * snapshotScale)
        pointsPerKM = max(anchor.width, anchor.height) / span
        let cosLat = cos(anchorCenter.latitude * .pi / 180)
        let world = MKMapRect.world
        let units = world.width / (2 * .pi * GeoPoint.earthRadius * cosLat * pointsPerKM)
        let focus = MKMapPoint(CLLocationCoordinate2D(latitude: anchorCenter.latitude, longitude: anchorCenter.longitude))
        // MapKit's y axis points south. Offset the top-left corner directly
        // from the same focus even for viewports above or left of the anchor.
        var rect = MKMapRect(x: focus.x + (viewport.minX - anchor.midX) * units,
                             y: focus.y - (viewport.maxY - anchor.midY) * units,
                             width: size.width * units, height: size.height * units)
        // Reject views MapKit would clamp, so markers stay aligned with the image.
        let limit = MKMapPoint(CLLocationCoordinate2D(latitude: 85, longitude: 0)).y
        guard rect.width > 0, rect.height > 0, rect.width < world.width, rect.midX.isFinite,
              rect.minY >= limit, rect.maxY <= world.height - limit else { return nil }
        // A neighboring screen can lie entirely beyond the date line.
        // Move it by whole worlds without clipping the visible rectangle.
        if rect.midX < 0 || rect.midX > world.width {
            rect.origin.x -= floor(rect.midX / world.width) * world.width
        }
        mercatorRect = rect
        if viewport.midX == anchor.midX && viewport.midY == anchor.midY {
            center = anchorCenter
        } else {
            let midpoint = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
            center = GeoPoint(latitude: midpoint.latitude, longitude: midpoint.longitude)
        }
        // Scale varies with latitude. Use the farthest corner for tracking.
        var farthest = 0.0
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                let corner = MKMapPoint(x: x, y: y).coordinate
                farthest = max(farthest, center.distance(to: GeoPoint(latitude: corner.latitude,
                                                                      longitude: corner.longitude)))
            }
        }
        radius = farthest
    }

    var origin: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }

    func project(_ coordinate: GeoPoint) -> CGPoint {
        let point = MKMapPoint(CLLocationCoordinate2D(latitude: coordinate.latitude,
                                                    longitude: coordinate.longitude))
        // Use the nearest copy of the world, so passes across the date line stay continuous.
        let dx = (point.x - mercatorRect.midX).remainder(dividingBy: MKMapRect.world.width)
        return CGPoint(x: origin.x + dx * size.width / mercatorRect.width,
                       y: origin.y + (mercatorRect.midY - point.y) * size.height / mercatorRect.height)
    }

    func coordinate(at point: CGPoint) -> GeoPoint {
        if point == origin { return center }
        let x = mercatorRect.midX + (point.x - origin.x) * mercatorRect.width / size.width
        let y = mercatorRect.midY - (point.y - origin.y) * mercatorRect.height / size.height
        let position = MKMapPoint(x: x, y: y).coordinate
        return GeoPoint(latitude: position.latitude, longitude: position.longitude)
    }
}
