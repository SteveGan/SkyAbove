import MapKit

/// An overscanned snapshot can move under a screen-sized traffic layer.
/// Both frames are in the visible projection's coordinates, y pointing up.
struct MapMotion {
    let size: CGSize
    let start: CGRect
    let end: CGRect
    let time: CFTimeInterval

    init(source: AppleImagery.Viewport, map: Projection, next: Projection, time: CFTimeInterval,
         offline: Bool = false) {
        size = map.size
        self.time = time
        let frame = Self.frame(source.mercatorRect, in: map)
        // A disconnect can interrupt the first snapshot. Keep the selected
        // coordinate centered by cropping the available image while offline.
        if offline, !frame.contains(map.bounds), frame.contains(map.origin) {
            let x = min(map.origin.x - frame.minX, frame.maxX - map.origin.x)
            let y = min(map.origin.y - frame.minY, frame.maxY - map.origin.y)
            let zoom = max(map.origin.x / max(x, 0.01), map.origin.y / max(y, 0.01))
            let crop = CGAffineTransform(translationX: map.origin.x, y: map.origin.y)
                .scaledBy(x: zoom, y: zoom).translatedBy(x: -map.origin.x, y: -map.origin.y)
            start = frame.applying(crop)
            end = start
        } else {
            start = frame
            end = Self.frame(source.mercatorRect, in: next)
        }
    }

    private static func frame(_ source: MKMapRect, in view: Projection) -> CGRect {
        let rect = view.mercatorRect
        let scale = view.size.width / rect.width
        let dx = (source.midX - rect.midX).remainder(dividingBy: MKMapRect.world.width)
        return CGRect(x: view.origin.x + (dx - source.width / 2) * scale,
                      y: view.origin.y + (rect.midY - source.midY - source.height / 2) * scale,
                      width: source.width * scale, height: source.height * scale)
    }

    var coversView: Bool {
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 0.01, dy: 0.01)
        return start.contains(bounds) && end.contains(bounds)
    }

    /// Refresh after about half the margin has been consumed. Keep the
    /// existing artwork and traffic visible throughout the asynchronous load.
    var needsRefresh: Bool {
        let margin = max(0, min(start.width - size.width, start.height - size.height) * 0.24)
        let padded = CGRect(origin: .zero, size: size).insetBy(dx: 0.01 - margin, dy: 0.01 - margin)
        return !start.contains(padded) || !end.contains(padded)
    }

    func labels(_ labels: [CGRect], sourceSize: CGSize) -> [CGRect] {
        let transform = CGAffineTransform(translationX: start.minX, y: start.minY)
            .scaledBy(x: start.width / sourceSize.width, y: start.height / sourceSize.height)
        let bounds = CGRect(origin: .zero, size: size)
        return labels.compactMap {
            let box = $0.applying(transform)
            return box.intersects(bounds) ? box : nil
        }
    }
}
