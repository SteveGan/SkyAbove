import AppKit
import MapKit
import Testing
@testable import SkyAbove

@MainActor
struct AppleImageryTests {
    private let size = CGSize(width: 400, height: 250)

    private func view(_ span: Double = 180) throws -> Projection {
        try #require(Projection(mercatorCenter: .seattle, size: size, span: span))
    }

    private func sample() throws -> CGImage {
        try #require(Canvas.image(size: size, scale: 2, opaque: true) { ctx in
            ctx.setFillColor(0x357452.ink())
            ctx.fill(CGRect(origin: .zero, size: size))
        })
    }

    @Test func oversampledSpanCachesOnlyThePixelsForThisDisplay() async throws {
        let anchor = CGRect(origin: .zero, size: size)
        let map = try #require(Projection(spanning: .seattle, anchor: anchor, viewport: anchor,
                                          span: 380, snapshotScale: 1.5))
        let source = try #require(Canvas.image(size: map.snapshotSize, scale: 2) { ctx in
            ctx.setFillColor(0x357452.ink())
            ctx.fill(CGRect(origin: .zero, size: map.snapshotSize))
        })
        var requests = 0
        let provider = AppleImagery { _, _, _ in
            requests += 1
            return source
        }
        let first = AppleImagery.Viewport(map, scale: 2, style: .init(.explore), displaySize: size)
        let smaller = try #require(try await provider.image(for: map, viewport: first, allowNetwork: true))
        #expect(smaller.width == 800 && smaller.height == 500)
        let cached = try await provider.image(for: map, viewport: first, allowNetwork: false)
        #expect(cached === smaller)

        // Changing a logical resolution can leave the same map rectangle,
        // backing scale and source raster while increasing the target size.
        let second = AppleImagery.Viewport(map, scale: 2, style: .init(.explore), displaySize: map.snapshotSize)
        #expect(!first.coversSameArea(as: second))
        #expect(try await provider.image(for: map, viewport: second, allowNetwork: false) == nil)
        let native = try await provider.image(for: map, viewport: second, allowNetwork: true)
        #expect(native === source)
        #expect(requests == 2)
    }

    @Test func onlyTheCurrentViewportIsReused() async throws {
        let map = try view()
        let wide = try view(640)
        let image = try sample()
        var count = 0
        let provider = AppleImagery { _, _, _ in
            count += 1
            return image
        }
        #expect(try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: false) == nil)
        #expect(count == 0)
        for online in [true, true, false] {
            let original = try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: online)
            #expect(original === image)
        }
        #expect(count == 1)
        _ = try await provider.image(for: wide, style: .init(.satellite), scale: 2, allowNetwork: true)
        _ = try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: true)
        _ = try await provider.image(for: map, style: .init(.satellite), scale: 1, allowNetwork: true)
        #expect(count == 4)
        provider.clear()
        #expect(try await provider.image(for: map, style: .init(.satellite), scale: 1, allowNetwork: false) == nil)
    }

    @Test func failedRequestReturnsNoImageAndCanRetry() async throws {
        let map = try view()
        let image = try sample()
        var attempts = 0
        let provider = AppleImagery { _, _, _ in
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            return image
        }
        #expect(try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: true) == nil)
        let retry = try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: true)
        #expect(retry === image)
        #expect(attempts == 2)
    }

    @Test(arguments: [false, true])
    func unavailableStyleDoesNotEvictTheDisplayedImage(allowNetwork: Bool) async throws {
        let map = try view()
        let image = try sample()
        let provider = AppleImagery { _, appearance, _ in
            guard appearance.base == .satellite else { throw URLError(.notConnectedToInternet) }
            return image
        }
        _ = try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: true)
        let attempted = try await provider.image(for: map, style: .init(.explore), scale: 2, allowNetwork: allowNetwork)
        #expect(attempted == nil)
        let cached = try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: false)
        #expect(cached === image)
    }

    @Test func cancelledResultCannotReplaceNewRegion() async throws {
        let map = try view()
        let elsewhere = try #require(Projection(mercatorCenter: GeoPoint(latitude: 42, longitude: -71),
                                                size: size, span: 180))
        let late = try sample()
        let latest = try sample()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        var finish: CheckedContinuation<CGImage, Never>?
        let provider = AppleImagery { request, _, _ in
            if request.center == map.center {
                return await withCheckedContinuation {
                    finish = $0
                    signal.finish()
                }
            }
            return latest
        }
        let earlier = Task { try await provider.image(for: map, style: .init(.satellite), scale: 2, allowNetwork: true) }
        for await _ in started {}
        earlier.cancel()
        _ = try await provider.image(for: elsewhere, style: .init(.satellite), scale: 2, allowNetwork: true)
        finish?.resume(returning: late)
        await #expect(throws: CancellationError.self) { try await earlier.value }
        let visible = try await provider.image(for: elsewhere, style: .init(.satellite), scale: 2, allowNetwork: false)
        #expect(visible === latest)
    }

    @Test func togglingLabelsOnTheSameBackgroundReplacesAnnotations() throws {
        let layers = MapLayers()
        let image = try sample()
        let sprite = MapArtwork.Annotation(frame: CGRect(x: 40, y: 50, width: 40, height: 15),
                                           image: image, labelBounds: nil)
        layers.setMap(MapArtwork(size: size, background: image, annotations: [sprite], style: .satellite, lightExplore: false))
        let shade = try #require(layers.layer.sublayers?.first)
        #expect(shade.isHidden)
        #expect(layers.layer.sublayers?.count == 2)
        layers.setMap(MapArtwork(size: size, background: image, annotations: [], style: .satellite, lightExplore: false))
        #expect(layers.layer.sublayers == [shade])
        #expect(layers.layer.contents as AnyObject === image)
        layers.clear()
        #expect(layers.layer.contents == nil)
        #expect(layers.layer.sublayers?.isEmpty ?? true)
    }

    @Test func darkModeDimsOnlySatelliteImageryAndLeavesAnnotationsIntact() throws {
        let layers = MapLayers()
        let image = try sample()
        let box = CGRect(x: 130, y: 80, width: 140, height: 90)
        let label = MapArtwork.Annotation(frame: box, image: image, labelBounds: box)
        func pixels() throws -> Data {
            let rendered = Canvas.image(size: size, scale: 1) { layers.layer.render(in: $0) }
            return try #require(rendered?.dataProvider?.data as Data?)
        }
        layers.setMap(MapArtwork(size: size, background: image, annotations: [label], style: .satellite, lightExplore: false))
        let light = try pixels()
        layers.setDarkMode(true)
        let dark = try pixels()
        #expect(dark[1] < light[1])
        #expect(Double(dark[1]) >= 0.80 * Double(light[1]), "Keep at least 80% of the terrain sample’s green channel")
        let middle = (Int(size.height / 2) * Int(size.width) + Int(size.width / 2)) * 4
        #expect(dark[middle..<(middle + 4)] == light[middle..<(middle + 4)])
        layers.setDarkMode(false)
        #expect(try pixels() == light)

        layers.setDarkMode(true)
        layers.setMap(MapArtwork(size: size, background: image, annotations: [], style: .explore, lightExplore: false))
        #expect(try pixels() == light)
    }

    @Test(arguments: [false, true])
    func exploreUsesDefaultEmphasisAndFiltersAllPOIs(dark: Bool) throws {
        let appearance = MapAppearance(.explore, dark: dark)
        let map = try view()
        let options = try #require(appearance.options(for: map))
        let explore = try #require(options.preferredConfiguration as? MKStandardMapConfiguration)
        #expect(options.appearance?.name == (dark ? .darkAqua : .aqua))
        #expect(explore.emphasisStyle == .default)
        #expect(explore.showsTraffic == false)
        #expect(explore.pointOfInterestFilter == .excludingAll)
    }

    @Test func exploreOptionsDoNotAffectOtherMaps() throws {
        let map = try view()
        for base in BasemapStyle.allCases where base != .explore {
            #expect(MapAppearance(base, dark: true) == MapAppearance(base))
        }
        #expect(MapAppearance(.satellite).options(for: map)?.preferredConfiguration is MKImageryMapConfiguration)
    }

    @Test func onlyMatchingExploreAppearanceReusesImage() async throws {
        let map = try view()
        let image = try sample()
        var loads: [MapAppearance] = []
        let provider = AppleImagery { _, style, _ in
            loads.append(style)
            return image
        }
        let styles = [MapAppearance(.explore), MapAppearance(.explore, dark: true)]
        for style in styles {
            for online in [true, true, false] {
                let current = try await provider.image(for: map, style: style, scale: 2, allowNetwork: online)
                #expect(current === image)
            }
        }
        #expect(loads == styles)
    }

    @Test func styleChangesInvalidateTheImage() async throws {
        let map = try view()
        let image = try sample()
        var loads = [BasemapStyle]()
        let provider = AppleImagery { _, style, _ in
            loads.append(style.base)
            return image
        }
        for style: BasemapStyle in [.satellite, .explore, .explore, .satellite] {
            _ = try await provider.image(for: map, style: .init(style), scale: 2, allowNetwork: true)
        }
        #expect(loads == [.satellite, .explore, .satellite])
    }
}
