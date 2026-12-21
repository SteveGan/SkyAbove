import CoreGraphics
import CoreText
import Foundation

struct MapArtwork: Sendable {
    struct Annotation: Sendable {
        let frame: CGRect
        let image: CGImage
        let labelBounds: CGRect?
    }

    let id = UUID()
    let size: CGSize
    let background: CGImage
    let annotations: [Annotation]
    let style: BasemapStyle
    let lightExplore: Bool
    var cityLabels: [CGRect] { annotations.compactMap(\.labelBounds) }
}

struct MapPainter: Sendable {
    enum Failure: Error { case imageCreation }
    static let locationBlue = 0x007aff
    static let locationRadius = 8.0
    static let markerRimColor = 0xe5e5ea
    static let markerRimWidth = 2.0

    let map: Projection
    let palette: Palette
    let placeNames: Bool
    var showsCenter = true

    @concurrent
    func render(atlas: MapData, scale: Double, imagery: CGImage,
                appearance: MapAppearance = MapAppearance(.satellite)) async throws -> MapArtwork {
        try Task.checkCancellation()
        // Explore already includes place names in the MapKit image.
        var annotations = [MapArtwork.Annotation]()
        if placeNames && appearance.base == .satellite {
            annotations = try cities(atlas.cities, scale: scale)
        }
        if showsCenter && !appearance.base.isAbstract {
            annotations.append(try annotation(in: map.origin.box(36), scale: scale, draw: locationDot))
        }
        return MapArtwork(size: map.size, background: imagery, annotations: annotations,
                          style: appearance.base, lightExplore: appearance.lightExplore)
    }

    private func annotation(in rect: CGRect, scale: Double, label: CGRect? = nil,
                            draw: (CGContext) -> Void) throws -> MapArtwork.Annotation {
        let frame = rect.integral
        let image = Canvas.image(size: frame.size, scale: scale) { ctx in
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            draw(ctx)
        }
        guard let image else { throw Failure.imageCreation }
        return MapArtwork.Annotation(frame: frame, image: image, labelBounds: label)
    }

    private func cities(_ cities: [MapData.City], scale: Double) throws -> [MapArtwork.Annotation] {
        var labels = [MapArtwork.Annotation]()
        var used = showsCenter ? [map.origin.box(14)] : []
        for city in cities {
            let point = map.project(city.position)
            guard map.bounds.contains(point) else { continue }
            try Task.checkCancellation()
            let isCenter = showsCenter && hypot(point.x - map.origin.x, point.y - map.origin.y) < 22
            let major = city.population >= 300_000 || isCenter
            let fontSize = major ? 14.0 : 11.5
            let text = Canvas.text(city.name, size: fontSize,
                                   color: palette.text.ink(major ? 1 : 0.90), tracking: major ? 0.5 : 0.35, bold: major)
            let width = CTLineGetTypographicBounds(text, nil, nil, nil)
            let p = isCenter ? map.origin : point
            let box = CGRect(x: p.x - width / 2, y: p.y - (isCenter ? 33 : 22),
                             width: width, height: fontSize + 3)
            guard map.bounds.insetBy(dx: 22, dy: 26).contains(box),
                  !used.contains(where: { $0.intersects(box) || (!isCenter && $0.contains(point)) }) else { continue }
            let frame = box.union(p.box(5)).insetBy(dx: -8, dy: -8)
            let sprite = try annotation(in: frame, scale: scale, label: box.insetBy(dx: -5, dy: -4)) { ctx in
                ctx.setShadow(offset: .zero, blur: 3, color: 0x040c18.ink())
                if !isCenter {
                    ctx.setFillColor(palette.text.ink(major ? 0.9 : 0.66))
                    ctx.fillEllipse(in: p.box(major ? 2.2 : 1.45))
                    if major {
                        ctx.setStrokeColor(palette.text.ink(0.55))
                        ctx.setLineWidth(0.65)
                        ctx.strokeEllipse(in: p.box(4.5))
                    }
                }
                ctx.textPosition = CGPoint(x: box.minX, y: box.minY + 2)
                CTLineDraw(text, ctx)
            }
            labels.append(sprite)
            used.append(box.insetBy(dx: -35, dy: -35))
        }
        return labels
    }

    private func locationDot(_ ctx: CGContext) {
        ctx.setFillColor(Self.markerRimColor.ink())
        ctx.fillEllipse(in: map.origin.box(Self.locationRadius))
        ctx.setFillColor(Self.locationBlue.ink())
        ctx.fillEllipse(in: map.origin.box(Self.locationRadius - Self.markerRimWidth))
    }
}
