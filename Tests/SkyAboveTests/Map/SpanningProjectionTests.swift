import MapKit
import Testing
@testable import SkyAbove

struct SpanningProjectionTests {
    private let anchor = CGRect(x: -1512, y: 0, width: 1512, height: 982)

    @Test(arguments: [
        CGRect(x: 0, y: -300, width: 1080, height: 1920),
        CGRect(x: -3432, y: 140, width: 1920, height: 1080),
        CGRect(x: -1100, y: 982, width: 1728, height: 1080),
        CGRect(x: -1600, y: -1080, width: 1920, height: 1080)
    ])
    func offsetDisplaysMatchTheSameDesktopCoordinates(frame: CGRect) throws {
        let combined = anchor.union(frame)
        let focus = try #require(Projection(mercatorCenter: .seattle, size: anchor.size, span: 640))
        let canvas = try #require(Projection(spanning: .seattle, anchor: anchor, viewport: combined, span: 640))
        let screen = try #require(Projection(spanning: .seattle, anchor: anchor, viewport: frame, span: 640))
        #expect(screen.center == screen.coordinate(at: screen.origin))
        #expect(screen.pointsPerKM == focus.pointsPerKM)
        #expect(screen.size == frame.size)
        var farthest = 0.0
        for x in [frame.minX, frame.midX, frame.maxX] {
            for y in [frame.minY, frame.midY, frame.maxY] {
                let point = screen.coordinate(at: CGPoint(x: x - frame.minX, y: y - frame.minY))
                let relative = focus.project(point)
                #expect(abs(relative.x + anchor.minX - x) < 1e-7)
                #expect(abs(relative.y + anchor.minY - y) < 1e-7)
                let global = canvas.project(point)
                #expect(abs(global.x + combined.minX - x) < 1e-7)
                #expect(abs(global.y + combined.minY - y) < 1e-7)
                farthest = max(farthest, point.distance(to: screen.center))
            }
        }
        #expect(abs(screen.radius - farthest) < 1e-7)
    }

    @Test(arguments: [179.99, -179.99])
    func adjacentMapsJoinAcrossTheDateLine(longitude: Double) throws {
        let center = GeoPoint(latitude: 17, longitude: longitude)
        let dx = longitude > 0 ? anchor.width : -anchor.width
        let frame = anchor.offsetBy(dx: dx, dy: 0)
        let focus = try #require(Projection(spanning: center, anchor: anchor, viewport: anchor, span: 500))
        let other = try #require(Projection(spanning: center, anchor: anchor, viewport: frame, span: 500))
        #expect(focus.center == center)
        #expect(other.center.isValid)
        #expect(other.center.longitude.sign != center.longitude.sign)
        #expect(other.mercatorRect.minX >= 0)
        #expect(other.mercatorRect.maxX <= MKMapRect.world.width)
        for y in [0, anchor.height / 2, anchor.height] {
            let edge = CGPoint(x: dx > 0 ? anchor.width : 0, y: y)
            let adjacent = other.project(focus.coordinate(at: edge))
            #expect(abs(adjacent.x + dx - edge.x) < 1e-7)
            #expect(abs(adjacent.y - edge.y) < 1e-7)
        }
    }

    @Test(arguments: [84.0, -84.0])
    func onlyViewsCrossingTheLatitudeLimitAreRejected(latitude: Double) {
        let center = GeoPoint(latitude: latitude, longitude: 20)
        let square = CGRect(x: 0, y: 0, width: 800, height: 800)
        let dy = latitude > 0 ? square.height : -square.height
        let poleward = square.offsetBy(dx: 0, dy: dy)
        let equatorward = square.offsetBy(dx: 0, dy: -dy)
        #expect(Projection(spanning: center, anchor: square, viewport: square, span: 180) != nil)
        #expect(Projection(spanning: center, anchor: square, viewport: poleward, span: 180) == nil)
        #expect(Projection(spanning: center, anchor: square, viewport: equatorward, span: 180) != nil)
    }

    @MainActor
    @Test func movingTheEntireLayoutPreservesThePortraitAnchorsMap() throws {
        let portrait = CGRect(x: 1300, y: -150, width: 900, height: 1600)
        let map = try #require(Projection(spanning: .seattle, anchor: portrait, viewport: portrait, span: 640))
        let single = try #require(Projection(mercatorCenter: .seattle, size: portrait.size, span: 640))
        #expect(map.pointsPerKM == 1600.0 / 640)
        #expect(map.center == .seattle)
        let previous = AppleImagery.Viewport(single, scale: 2, style: .init(.satellite))
        #expect(previous == AppleImagery.Viewport(map, scale: 2, style: .init(.satellite)))
        #expect(previous.coversSameArea(as: AppleImagery.Viewport(map, scale: 1, style: .init(.satellite))) == false)
    }

    @MainActor
    @Test func cacheUsesTheExactExtentWhenTwoMapsHaveTheSameCenterAndRange() throws {
        let frame = anchor.offsetBy(dx: 0, dy: anchor.height)
        let above = try #require(Projection(spanning: .seattle, anchor: anchor, viewport: frame, span: 640))
        let single = try #require(Projection(mercatorCenter: above.center, size: frame.size, span: 640))
        #expect(single.pointsPerKM == above.pointsPerKM)
        #expect(single.mercatorRect.width != above.mercatorRect.width)
        let saved = AppleImagery.Viewport(above, scale: 2, style: .init(.satellite))
        let changed = AppleImagery.Viewport(single, scale: 2, style: .init(.satellite))
        let restyled = AppleImagery.Viewport(above, scale: 2, style: .init(.explore))
        #expect(saved.coversSameArea(as: changed) == false)
        #expect(saved != changed)
        #expect(saved.coversSameArea(as: restyled))
        #expect(saved != restyled)
    }

    @Test func extensionDoesNotReserveSpaceForADotOrMoveTheNearestCity() async throws {
        let atlas = try MapData()
        let city = try #require(atlas.cities.first)
        let center = city.position.moved(bearing: 270, kilometers: 10)
        let size = CGSize(width: 640, height: 400)
        let map = try #require(Projection(mercatorCenter: center, size: size, span: 640))
        let point = map.project(city.position)
        try #require(map.origin.box(14).contains(point))
        let image = try #require(Canvas.image(size: size, scale: 1) { _ in })
        let painter = MapPainter(map: map, palette: .pacific, placeNames: true, showsCenter: false)
        let artwork = try await painter.render(atlas: atlas, scale: 1, imagery: image)
        #expect(artwork.annotations.count == artwork.cityLabels.count)
        let first = try #require(artwork.cityLabels.first)
        #expect(abs(first.midX - point.x) < 1e-7)
        let explore = try await painter.render(atlas: atlas, scale: 1, imagery: image, appearance: .init(.explore))
        #expect(explore.annotations.isEmpty)
    }
}
