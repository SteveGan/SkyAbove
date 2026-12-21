import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct AbstractDesktopTests {
    private let frame = CGRect(x: 0, y: 0, width: 320, height: 200)

    private func localImagery() -> AppleImagery {
        AppleImagery { _, _, _ in
            Issue.record("A local wallpaper requested a map snapshot")
            throw URLError(.notConnectedToInternet)
        }
    }

    @Test func localTextureIgnoresGeographyAndHidesAnnotations() async throws {
        let provider = localImagery()
        let appearance = MapAppearance(.christmas)
        let map = try #require(Projection(mercatorCenter: .seattle, size: frame.size, span: 400))
        #expect(appearance.options(for: map) == nil)
        let image = try #require(try await provider.image(for: map, style: appearance, scale: 2, allowNetwork: true))
        #expect(image.width == 640 && image.height == 400)
        let moved = try #require(Projection(mercatorCenter: .init(latitude: 35, longitude: 139),
                                            size: frame.size, span: 180))
        let reused = try await provider.image(for: moved, style: appearance, scale: 2, allowNetwork: false)
        #expect(reused === image)

        let painter = MapPainter(map: map, palette: .pacific, placeNames: true)
        let art = try await painter.render(atlas: MapData(), scale: 2, imagery: image, appearance: appearance)
        #expect(art.style == .christmas)
        #expect(art.annotations.isEmpty)
        let layers = MapLayers()
        layers.setMap(art)
        layers.setHalo(.pulsing)
        layers.setDarkMode(true)
        #expect(layers.layer.sublayers?.isEmpty ?? true)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func failedAppleMapKeepsArtworkAndTrackingAvailable(following: Bool) async throws {
        _ = NSApplication.shared
        let atlas = try MapData()
        let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in
            throw URLError(.notConnectedToInternet)
        })
        desktop.window.alphaValue = 0
        defer { desktop.close() }
        for style in [BasemapStyle.christmas, .satellite] {
            let settings = Preferences(span: 300, mapStyle: style)
            await withCheckedContinuation { done in
                desktop.reload(atlas: atlas, center: .seattle, settings: settings, appearance: MapAppearance(style),
                               allowNetwork: true, following: following ? .aircraft : nil) { done.resume() }
            }
        }
        #expect(desktop.mapState == .unavailable)
        #expect(desktop.snapshot?.artwork.style == .christmas)
        #expect(desktop.waitingForMap == false)
        let settings = Preferences(span: 300, mapStyle: .christmas)
        desktop.reload(atlas: atlas, center: .seattle, settings: settings, appearance: MapAppearance(settings.mapStyle),
                       allowNetwork: false, following: following ? .aircraft : nil) {}
        #expect(desktop.mapState == .ready)
        #expect(desktop.waitingForMap == false)
        #expect(desktop.snapshot?.artwork.style == .christmas)
    }

    @Test(.timeLimit(.minutes(1)))
    func offlineFollowReusesTheArtworkAndScrollsTheEvergreenBackground() async throws {
        _ = NSApplication.shared
        let atlas = try MapData()
        let desktop = Desktop(frame: frame, scale: 1, imagery: localImagery())
        desktop.window.alphaValue = 0
        defer { desktop.close() }
        let settings = Preferences(span: 180, mapStyle: .christmas)
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let origin = GeoPoint(latitude: 35, longitude: 139)
        let camera = FollowCamera(center: origin, next: origin.moved(bearing: 90, kilometers: 5), date: date)
        let flight = Flight(id: "1", label: "ONE", heading: 0, observedAt: date, origin: origin,
                            speedKnots: 200)
        await withCheckedContinuation { done in
            desktop.reload(atlas: atlas, center: .seattle, settings: settings, appearance: MapAppearance(settings.mapStyle),
                           allowNetwork: false, following: .satellite) { done.resume() }
        }
        try #require(desktop.mapState == .ready)
        let snapshot = try #require(desktop.snapshot)
        #expect(snapshot.artwork.style == .christmas)
        #expect(snapshot.artwork.size == frame.size)
        #expect(snapshot.showsCenter == false)
        let needsRefill = desktop.pan(to: camera, span: Double(settings.span), at: 10, offline: false)
        #expect(needsRefill == false)
        #expect(desktop.mapMotion == nil)
        #expect(desktop.waitingForMap == false)
        #expect(desktop.artwork?.id == snapshot.artwork.id)
        #expect(desktop.map?.center == camera.center)
        let markers = desktop.refresh(at: date, animated: true, fadeChanges: false, flights: [flight],
                                      satellites: [], settings: settings, mediaTime: 10)
        let marker = try #require(markers.first)
        #expect(marker.point == desktop.map?.origin)
        #expect(marker.destination.x < marker.point.x)
        #expect(marker.destination.y > marker.point.y)
        let overlay = try #require(desktop.window.contentView?.layer?.sublayers?.last)
        let names = overlay.sublayers?.first?.sublayers?.flatMap { $0.sublayers ?? [] }.compactMap(\.name)
        #expect(names?.contains("SkyAbove.christmasBulb") == true)
        func evergreen() -> CALayer? {
            let maps = desktop.window.contentView?.layer?.sublayers ?? []
            return maps.flatMap { $0.sublayers ?? [] }.first { $0.name == "SkyAbove.evergreen" }
        }
        #expect(evergreen() == nil)
        _ = desktop.refresh(at: date, animated: true, fadeChanges: true, flights: [flight],
                            satellites: [], settings: settings, mediaTime: CACurrentMediaTime())
        #expect(evergreen()?.animation(forKey: "pan") != nil)
        #expect(desktop.artwork?.id == snapshot.artwork.id)
    }
}
