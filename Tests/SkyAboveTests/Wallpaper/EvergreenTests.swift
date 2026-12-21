import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct EvergreenTests {
    private let size = CGSize(width: 320, height: 180)

    private func view(_ center: GeoPoint) throws -> Projection {
        try #require(Projection(mercatorCenter: center, size: size, span: 180))
    }

    @Test(arguments: [1.0, 2.0])
    func adjacentTilesHaveTheSameContrastAsNearbyNeedles(scale: CGFloat) throws {
        let size = CGSize(width: 721, height: 419)
        let image = try #require(Evergreen.background(size: size, scale: scale))
        let pixels = try #require(image.dataProvider?.data as Data?)
        // Compare the green channel across each join with the eight neighboring
        // pixel pairs. This tolerates normal variation in the individual sprigs.
        func contrast(_ a: Int, _ b: Int, count: Int, step: Int) -> Int {
            var sum = 0
            for index in 0..<count {
                let i = index * step + 1
                sum += abs(Int(pixels[i + a]) - Int(pixels[i + b]))
            }
            return sum
        }
        let row = image.bytesPerRow
        for (count, step, extent, spacing) in [(image.height, row, image.width, 4),
                                               (image.width, 4, image.height, row)] {
            let last = (extent - 1) * spacing
            let join = contrast(0, last, count: count, step: step)
            var nearby = 0
            for distance in 0..<4 {
                let offset = distance * spacing
                nearby += contrast(offset, offset + spacing, count: count, step: step)
                nearby += contrast(last - offset, last - offset - spacing, count: count, step: step)
            }
            #expect(nearby > 0)
            #expect(join * 4 < nearby)
        }
    }

    @Test func crossingTheDateLineAndTileEdgesKeepsTheProjectedSpeed() throws {
        let artworkID = UUID()
        var map = try view(GeoPoint(latitude: 0, longitude: 179.98))
        var previous: EvergreenMotion?
        for tick in 0..<60 {
            let next = try view(map.center.moved(bearing: 50, kilometers: 8))
            let camera = ArtworkCamera(map: map, next: next)
            let time = Double(tick) * Tracking.animationInterval
            let motion = EvergreenMotion(artworkID: artworkID, camera: camera, previous: previous,
                                         time: time, localTime: time, animated: true)
            let from = previous?.end ?? .zero
            #expect(abs((motion.start.x - from.x).remainder(dividingBy: size.width)) < 0.001)
            #expect(abs((motion.start.y - from.y).remainder(dividingBy: size.height)) < 0.001)
            let delta = next.project(map.center)
            #expect(abs(motion.end.x - motion.start.x - (delta.x - next.origin.x)) < 0.001)
            #expect(abs(motion.end.y - motion.start.y - (delta.y - next.origin.y)) < 0.001)
            for point in [motion.start, motion.end] {
                #expect(abs(point.x) <= size.width)
                #expect(abs(point.y) <= size.height)
            }
            previous = motion
            map = next
        }
        #expect(map.center.longitude < 0)
    }

    @Test func desktopAndPreviewReuseOneTextureAndStopWithoutMovingTheMapLayer() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let image = try #require(Evergreen.background(size: size, scale: 2))
        let artwork = MapArtwork(size: size, background: image, annotations: [], style: .christmas, lightExplore: false)
        let map = try view(.seattle)
        let camera = ArtworkCamera(map: map, next: try view(map.center.moved(bearing: 90, kilometers: 6)))
        let desktop = MapLayers()
        desktop.setMap(artwork)
        desktop.layer.beginTime = 3
        let preview = MapLayers()
        preview.setMap(artwork)
        preview.setMapScale(0.5)
        let motion = try #require(desktop.panEvergreen(camera: camera, at: 10, animated: true))
        preview.panEvergreen(motion)
        let group = try #require(desktop.layer.sublayers?.first)
        let tiles = try #require(group.sublayers)
        #expect(tiles.count == 9)
        #expect(tiles.allSatisfy { $0.contents as AnyObject === image })
        #expect(motion.end.x < motion.start.x)
        for layers in [desktop, preview] {
            let sheet = try #require(layers.layer.sublayers?.first)
            let pan = try #require(sheet.animation(forKey: "pan") as? CABasicAnimation)
            #expect(pan.fromValue as? CGPoint == motion.start)
            #expect(pan.toValue as? CGPoint == motion.end)
            #expect(pan.beginTime == layers.layer.convertTime(10, from: nil))
            #expect(pan.duration == Tracking.animationInterval)
            #expect(layers.layer.position == .zero)
        }
        let interrupted = try #require(desktop.panEvergreen(camera: camera, at: 10.25, animated: true))
        #expect(abs(interrupted.start.x - motion.end.x * 0.25) < 0.001)
        #expect(group.sublayers == tiles)
        let still = try #require(desktop.panEvergreen(camera: camera, at: 10.50, animated: false))
        #expect(still.start == still.end)
        #expect(group.position == still.end)
        #expect(group.animation(forKey: "pan") == nil)

        desktop.panEvergreen(nil)
        let covered = try #require(desktop.panEvergreen(camera: camera, at: 11, animated: true, covered: true))
        #expect(abs(covered.start.x - still.end.x) < 0.001)
        preview.panEvergreen(covered)
        #expect(desktop.layer.sublayers?.isEmpty ?? true)
        #expect(desktop.layer.contents as AnyObject === image)
        #expect(preview.layer.sublayers?.first?.animation(forKey: "pan") != nil)
        preview.panEvergreen(nil)
        #expect(preview.layer.sublayers?.isEmpty ?? true)
        #expect(preview.layer.contents as AnyObject === image)
        desktop.endPan()
        let reset = try #require(desktop.panEvergreen(camera: camera, at: 12, animated: true))
        #expect(reset.start == .zero)
        desktop.setMap(MapArtwork(size: size, background: image, annotations: [], style: .explore, lightExplore: false))
        desktop.panEvergreen(reset)
        #expect(desktop.layer.sublayers?.isEmpty ?? true)
    }
}
