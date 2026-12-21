import AppKit
import Testing
@testable import SkyAbove

struct RenderingTests {
    @Test(arguments: Palette.allCases)
    func satelliteAnnotationsRespectScaleAndStayInBounds(_ palette: Palette) async throws {
        let size = CGSize(width: 480, height: 320)
        let map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        let image = try #require(Canvas.image(size: size, scale: 2, opaque: true) { _ in })
        let painter = MapPainter(map: map, palette: palette, placeNames: true)
        let artwork = try await painter.render(atlas: MapData(), scale: 2, imagery: image)

        #expect(!artwork.cityLabels.isEmpty)
        #expect(artwork.cityLabels.allSatisfy { map.bounds.contains($0) })
        let pixelsInLabels = artwork.annotations.reduce(0) { $0 + $1.image.width * $1.image.height }
        #expect(pixelsInLabels < image.width * image.height)
        for annotation in artwork.annotations {
            #expect(annotation.image.width == Int(annotation.frame.width * 2))
            #expect(annotation.image.height == Int(annotation.frame.height * 2))
            let pixels = try #require(annotation.image.dataProvider?.data as Data?)
            #expect(pixels.contains { $0 > 0 })
        }
    }

    @Test @MainActor func desktopStacking() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { return }
        let desktop = Desktop(screen: screen)
        defer { desktop.close() }
        let level = desktop.window.level.rawValue
        #expect(level > Int(CGWindowLevelForKey(.desktopWindow)))
        #expect(level < Int(CGWindowLevelForKey(.desktopIconWindow)))
        #expect(desktop.window.ignoresMouseEvents)
        #expect(!desktop.window.canBecomeKey)
        #expect(desktop.window.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(desktop.window.frame == screen.frame)
    }

    @Test func aircraftRotationAndExpiry() throws {
        let size = CGSize(width: 1200, height: 900)
        // An eastbound great-circle track stays horizontal on the equator.
        let center = GeoPoint(latitude: 0, longitude: 0)
        let map = try #require(Projection(mercatorCenter: center, size: size, span: 640))
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let report = Flight(id: "1", label: "TEST", heading: 90, observedAt: date,
                            origin: center, speedKnots: 480)
        let visible = Marker.samples(at: date, map: map, flights: [report], satellites: [])
        let marker = try #require(visible.first)
        #expect(abs(marker.rotation + .pi / 2) < 0.0001)
        #expect(hypot(marker.point.x - map.origin.x, marker.point.y - map.origin.y) < 1e-8)
        let next = Marker.samples(at: date.addingTimeInterval(5), map: map, flights: [report], satellites: [])
        #expect(try #require(next.first).point.x > marker.point.x)
        #expect(Marker.samples(at: date.addingTimeInterval(61), map: map, flights: [report], satellites: []).isEmpty)
    }
}
