import CoreGraphics
import Foundation
import Testing
@testable import SkyAbove

struct ImageryArtworkTests {
    private let size = CGSize(width: 480, height: 320)

    private func imagery() throws -> CGImage {
        let image = Canvas.image(size: size, scale: 2, opaque: true) { context in
            context.setFillColor(0x305238.ink())
            context.fill(CGRect(origin: .zero, size: size))
        }
        return try #require(image)
    }

    @Test func switchingCitiesReusesTheSatelliteImageAndKeepsTheBeacon() async throws {
        let atlas = try MapData()
        let image = try imagery()
        let map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        let names = MapPainter(map: map, palette: .pacific, placeNames: true)
        let plain = MapPainter(map: map, palette: .pacific, placeNames: false)
        let labeled = try await names.render(atlas: atlas, scale: 2, imagery: image)
        let unlabeled = try await plain.render(atlas: atlas, scale: 2, imagery: image)

        #expect(labeled.id != unlabeled.id)
        #expect(labeled.cityLabels.isEmpty == false)
        #expect(unlabeled.cityLabels.isEmpty)
        for artwork in [labeled, unlabeled] {
            #expect(artwork.style == .satellite)
            #expect(!artwork.lightExplore)
            #expect(artwork.background === image)
            #expect(artwork.annotations.count == artwork.cityLabels.count + 1)
            #expect(artwork.annotations.last?.frame == map.origin.box(36))
        }
    }

    @Test(arguments: [true, false])
    func exploreAlwaysUsesNativeLabels(dark: Bool) async throws {
        let image = try imagery()
        let map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        let painter = MapPainter(map: map, palette: .pacific, placeNames: true)
        let artwork = try await painter.render(atlas: MapData(), scale: 2, imagery: image,
                                               appearance: MapAppearance(.explore, dark: dark))

        #expect(artwork.style == .explore)
        #expect(artwork.lightExplore == !dark)
        #expect(artwork.background === image)
        #expect(artwork.cityLabels.isEmpty)
        #expect(artwork.annotations.count == 1)
        #expect(artwork.annotations.first?.frame == map.origin.box(36))
    }
}
