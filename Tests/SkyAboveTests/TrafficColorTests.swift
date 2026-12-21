import AppKit
import Testing
@testable import SkyAbove

struct TrafficColorTests {
    @Test(arguments: Palette.allCases)
    func darkExploreAndOtherMapsKeepOriginalColors(_ palette: Palette) {
        let colors = palette.trafficColors(lightExplore: false)
        switch palette {
        case .pacific: #expect(colors == (0xffd297, 0x69f3ea))
        case .twilight: #expect(colors == (0xffcd88, 0xc3c1ff))
        case .graphite: #expect(colors == (0xfffffa, 0x88ccf5))
        }
    }

    @Test(arguments: Palette.allCases)
    func onlyLightExploreUsesYellowAircraftAndBlueSatellites(_ palette: Palette) {
        for style in BasemapStyle.allCases {
            for dark in [false, true] {
                let appearance = MapAppearance(style, dark: dark)
                let colors = palette.trafficColors(lightExplore: appearance.lightExplore)
                let expected = style == .explore && !dark ? (0xffd43b, 0x345e9d) : (palette.flight, palette.satellite)
                #expect(colors == expected)
            }
        }
    }

    @Test(arguments: [Marker.Icon.airliner, .satellite], [1, 2])
    func lightSpritesKeepSolidFillsAndSoftEdges(icon: Marker.Icon, scale: Int) throws {
        let colors = Palette.pacific.trafficColors(lightExplore: true)
        let satellite = icon == .satellite
        let image = try #require(Sprite.icon(icon, color: satellite ? colors.satellite : colors.flight,
                                             scale: Double(scale), lightExplore: true))
        let pixels = try #require(image.dataProvider?.data as Data?)
        let y = image.height / 2 + (satellite ? 0 : 2 * scale)
        func rgba(_ x: Int) -> [UInt8] {
            let offset = y * image.bytesPerRow + (image.width / 2 + x * scale) * 4
            return Array(pixels[offset..<(offset + 4)])
        }
        let fill: [UInt8] = satellite ? [52, 94, 157, 255] : [255, 212, 59, 255]
        #expect(rgba(0) == fill)
        #expect(rgba(7) == fill)
        // The black edge overlaps the white glow and a faint blue shadow.
        let edge = rgba(satellite ? 9 : 10)
        #expect((50...210).contains(edge[3]))
        let rgb = edge.prefix(3)
        #expect(rgb.allSatisfy { $0 < 65 })
        #expect(abs(Int(edge[2]) - Int(edge[0])) <= 12)
        #expect(rgba(satellite ? 10 : 11)[3] < edge[3])
    }

    @Test(arguments: [1.0, 2.0])
    func yellowAircraftRetainDarkCallSignsOnTheHoverCard(scale: Double) throws {
        let color = Palette.pacific.trafficColors(lightExplore: true).flight
        let card = try #require(Sprite.hoverLabel("ASA123", color: color, scale: scale, lightExplore: true))
        let bytes = try #require(card.dataProvider?.data as Data?)
        let inset = Int(5 * scale)
        let hasDarkInk = (inset..<(card.height - inset)).contains { y in
            (inset..<(card.width - inset)).contains { x in
                let offset = card.bytesPerRow * y + 4 * x
                return bytes[offset] < 90 && bytes[offset + 2] < 145 && bytes[offset + 3] > 230
            }
        }
        #expect(hasDarkInk)
    }
}
