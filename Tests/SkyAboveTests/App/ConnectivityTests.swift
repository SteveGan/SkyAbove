import AppKit
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct ConnectivityTests {
    private let frame = CGRect(x: 0, y: 0, width: 640, height: 400)

    private func waitUntil(_ ready: () -> Bool) async {
        while !ready() {
            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking {
                _ = ready()
            } onChange: {
                signal.finish()
            }
            for await _ in changes {}
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func disconnectClearsBothLayersAndHiddenPreviewThenResumesWithTheSameMap() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // A real cached orbit with a fresh epoch keeps this test independent
        // of the network, the user's catalog and the satellite's current pass.
        let cache = URL.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: cache) }
        let now = Date.now
        let epoch = now.ISO8601Format(.init(includingFractionalSeconds: true)).dropLast()
        let csv = Data("""
        OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT
        ISS,1998-067A,\(epoch),15.499,.0007,51.63,116,137,302,0,U,25544,999,60007,.0001,0,0
        """.utf8)
        try csv.write(to: cache)
        let satellite = try #require(SatelliteCatalog.decode(csv, at: now).first)
        let center = try #require(satellite.position(at: now))
        let orbits = SatelliteService(cacheURL: cache, download: {
            Issue.record("The current catalog should be reused")
            throw URLError(.badServerResponse)
        })
        let aircraft = FlightService { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200,
                                                       httpVersion: nil, headerFields: nil))
            let json = """
            {"now":\(Date.now.timeIntervalSince1970 * 1_000),"ac":[
              {"hex":"123abc","lat":\(center.latitude),"lon":\(center.longitude),
               "alt_baro":30000,"gs":360,"track":90,"seen_pos":0}
            ]}
            """
            return (Data(json.utf8), response)
        }
        let settings = Preferences(placeNames: false, fixedCenter: center)
        settings.save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var mapRequests = 0
        let provider = AppleImagery { _, _, _ in
            mapRequests += 1
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft, orbits: orbits,
                                 makeDesktops: { [desktop] })
        defer { model.stop() }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        defer { window.close() }
        let preview = PreviewOverlay.Viewport(frame: frame)
        window.contentView = preview
        model.preview = preview
        preview.configure(palette: settings.palette, lightExplore: false)
        window.orderFrontRegardless()
        preview.layoutSubtreeIfNeeded()

        model.resetScreens()
        await waitUntil { !model.loadingMap }
        let map = try #require(model.previewMap)
        preview.display(map)
        #expect(model.locationHalo == .hidden)
        model.setOnline(true)
        await waitUntil { model.flightCount == 1 && model.satelliteCount == 1 }
        let surface = try #require(desktop.window.contentView?.layer)
        let content = try #require(preview.layer?.sublayers?.first)
        let desktopIcons = try #require(surface.sublayers?.last)
        let previewIcons = try #require(content.sublayers?.last)
        #expect(desktop.hasHoverTargets)
        #expect(desktopIcons.sublayers?.count == 2)
        #expect(previewIcons.sublayers?.count == 2)
        // Only Reduce Motion should suppress live animations, even on battery.
        let shouldAnimate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #expect(model.locationHalo == (shouldAnimate ? .pulsing : .steady))
        let planeDepth = Marker.Kind.aircraft.depth(subscribed: false)
        for icons in [desktopIcons, previewIcons] {
            let plane = try #require(icons.sublayers?.first { $0.zPosition == planeDepth })
            #expect((plane.animation(forKey: "position") != nil) == shouldAnimate)
        }
        let halos = try [surface, content].map { parent in
            try #require(parent.sublayers?.first?.sublayers?.last?.sublayers?.first)
        }
        for halo in halos {
            #expect((halo.animation(forKey: "pulse") != nil) == shouldAnimate)
            if !shouldAnimate { #expect(halo.opacity > 0) }
        }

        window.orderOut(nil)
        model.setOnline(false)
        #expect(!desktop.hasHoverTargets)
        #expect(desktopIcons.sublayers?.isEmpty != false)
        #expect(previewIcons.sublayers?.isEmpty != false)
        #expect(model.flightCount == 0 && model.satelliteCount == 0)
        #expect(model.settings == settings)
        #expect(Preferences.load(from: defaults) == settings)
        #expect(model.previewMap?.id == map.id)
        for halo in halos {
            #expect(halo.animationKeys()?.isEmpty != false)
            #expect(halo.opacity == 0)
        }

        window.orderFrontRegardless()
        model.setOnline(true)
        #expect(model.locationHalo != .hidden)
        await waitUntil { model.flightCount == 1 && model.satelliteCount == 1 }
        #expect(previewIcons.sublayers?.count == 2)
        #expect(desktop.hasHoverTargets)
        #expect(model.previewMap?.id == map.id)
        #expect(mapRequests == 1)

        // Turning off the wallpaper must also clear a hidden panel's live layers.
        window.orderOut(nil)
        model.settings.wallpaperEnabled = false
        #expect(desktop.window.isVisible == false)
        #expect(desktop.hasHoverTargets == false)
        #expect(model.flightCount == 0 && model.satelliteCount == 0)
        #expect(model.previewMap?.id == map.id)
        let previewMap = try #require(content.sublayers?.first)
        #expect(previewMap.contents as AnyObject === map.background)
        #expect(previewIcons.sublayers?.isEmpty != false)
        for halo in halos {
            #expect(halo.animationKeys()?.isEmpty != false)
            #expect(halo.opacity == 0)
        }
        #expect(mapRequests == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func offlineMapWaitsForReconnectAndWakeEvenWithoutTraffic() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var requests = 0
        let provider = AppleImagery { _, _, _ in
            requests += 1
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.setOnline(false)
        model.resetScreens()
        await waitUntil { !model.loadingMap }
        #expect(requests == 0)
        #expect(!model.canRetryImagery)
        #expect(model.mapError != nil)
        #expect(model.locationHalo == .hidden)
        model.setSleeping(true)
        model.setOnline(true)
        await waitUntil { !model.loadingMap }
        #expect(requests == 0)
        #expect(model.canRetryImagery == false)
        #expect(model.locationHalo == .hidden)

        model.setSleeping(false)
        await waitUntil { !model.loadingMap }
        let map = try #require(model.previewMap)
        #expect(model.mapError == nil)
        #expect(model.locationHalo != .hidden)
        model.setSleeping(true)
        #expect(model.locationHalo == .hidden)
        model.setOnline(false)
        model.setSleeping(false)
        #expect(model.locationHalo == .hidden)
        #expect(model.previewMap?.id == map.id)
        model.setOnline(true)
        #expect(model.locationHalo != .hidden)
        #expect(model.previewMap?.id == map.id)
        #expect(requests == 1)
        #expect(!model.settings.satellites && !model.settings.flights)
    }
}
