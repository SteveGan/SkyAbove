import AppKit
import Foundation
import Testing
@testable import SkyAbove

struct LocationDotTests {
    @Test(arguments: Palette.allCases, [1, 2])
    func blueDotHasALightGrayEdgeAndNoGlow(palette: Palette, scale: Int) async throws {
        let size = CGSize(width: 160, height: 120)
        let map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        let image = try #require(Canvas.image(size: size, scale: Double(scale)) { _ in })
        let painter = MapPainter(map: map, palette: palette, placeNames: false)
        let artwork = try await painter.render(atlas: MapData(), scale: Double(scale), imagery: image)
        let dot = try #require(artwork.annotations.last)
        #expect(dot.frame.midX == map.origin.x)
        #expect(dot.frame.midY == map.origin.y)

        let pixels = try #require(dot.image.dataProvider?.data as Data?)
        let midX = dot.image.width / 2
        let midY = dot.image.height / 2
        try #require(midX >= 8 * scale && midY >= 8 * scale)
        func rgba(at offset: Int) -> [UInt8] {
            let start = midY * dot.image.bytesPerRow + (midX + offset * scale) * 4
            return Array(pixels[start..<(start + 4)])
        }
        #expect(rgba(at: 0) == [0, 122, 255, 255])
        #expect(rgba(at: 4) == [0, 122, 255, 255])
        #expect(rgba(at: 6) == [229, 229, 234, 255])

        // Allow one pixel for antialiasing at the 8-point outer radius.
        let hasGlow = (0..<dot.image.height).contains { y in
            (0..<dot.image.width).contains { x in
                let alpha = pixels[y * dot.image.bytesPerRow + x * 4 + 3]
                return alpha > 0 && hypot(Double(x - midX) + 0.5, Double(y - midY) + 0.5) > Double(8 * scale + 1)
            }
        }
        #expect(hasGlow == false)
    }
}

@MainActor
struct LocationHaloTests {
    @Test func onlyTheHaloAnimatesAndTheOfflineDotKeepsItsSize() async throws {
        let size = CGSize(width: 1200, height: 800)
        let map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        let image = try #require(Canvas.image(size: size, scale: 1) { _ in })
        let painter = MapPainter(map: map, palette: .pacific, placeNames: false)
        let artwork = try await painter.render(atlas: MapData(), scale: 1, imagery: image)
        let layers = MapLayers()
        layers.setMap(artwork)
        let location = try #require(layers.layer.sublayers?.last)
        let halo = try #require(location.sublayers?.first)
        let dot = try #require(location.sublayers?.last)
        let frame = dot.frame
        #expect(halo.opacity == 0)
        #expect(location.position == map.origin)
        #expect(halo.position == dot.position)

        layers.setHalo(.pulsing)
        let cycle = try #require(halo.animation(forKey: "pulse") as? CAAnimationGroup)
        #expect(cycle.duration == 2.5)
        #expect(cycle.repeatCount == .infinity)
        #expect(cycle.animations?.compactMap { ($0 as? CABasicAnimation)?.keyPath } == ["transform", "opacity"])
        #expect(dot.animationKeys()?.isEmpty != false)
        #expect(location.animationKeys()?.isEmpty != false)

        layers.setHalo(.steady)
        #expect(halo.animationKeys()?.isEmpty != false)
        #expect(halo.opacity > 0)
        layers.setHalo(.pulsing)
        layers.setHalo(.hidden)
        #expect(halo.animationKeys()?.isEmpty != false)
        #expect(halo.opacity == 0)
        #expect(dot.frame == frame)
        #expect(dot.opacity == 1)
        #expect(dot.contents as AnyObject === artwork.annotations.last?.image)

        layers.setMapScale(0.25)
        #expect(layers.layer.affineTransform().a * location.affineTransform().a == 1)
        layers.setHalo(.pulsing)
        layers.clear()
        #expect(halo.animationKeys()?.isEmpty != false)
        #expect(halo.superlayer == nil)
    }
}
