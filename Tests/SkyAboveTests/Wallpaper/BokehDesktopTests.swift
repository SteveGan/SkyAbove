import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct BokehDesktopTests {
    @Test(.timeLimit(.minutes(1)))
    func emptySkyKeepsBokehAboveThePanningBranchesOnEachVisibleSurface() async throws {
        _ = NSApplication.shared
        let atlas = try MapData()
        let settings = Preferences(span: 180, mapStyle: .christmas)
        let desktop = Desktop(frame: CGRect(x: 0, y: 0, width: 640, height: 400), scale: 1)
        desktop.window.alphaValue = 0
        defer { desktop.close() }
        await withCheckedContinuation { done in
            desktop.reload(atlas: atlas, center: .seattle, settings: settings, appearance: MapAppearance(.christmas),
                           allowNetwork: false, following: .satellite) { done.resume() }
        }
        let artwork = try #require(desktop.artwork)
        let preview = PreviewOverlay.Viewport(frame: CGRect(x: 0, y: 0, width: 240, height: 120))
        preview.configure(palette: settings.palette, lightExplore: false, style: .christmas)
        preview.display(artwork)
        preview.layoutSubtreeIfNeeded()
        let full = try #require(desktop.window.contentView?.layer?.sublayers?.first)
        let small = try #require(preview.layer?.sublayers?.first?.sublayers?.first)
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let time = CACurrentMediaTime()
        func refresh(moving: Bool) {
            _ = desktop.refresh(at: date, animated: moving, fadeChanges: moving, flights: [], satellites: [],
                                settings: settings, preview: preview, mediaTime: time)
        }
        func field(_ map: CALayer) -> CALayer? {
            map.sublayers?.first { $0.name == "SkyAbove.christmasBokeh" }
        }

        refresh(moving: true)
        let original = try #require(field(full))
        let camera = FollowCamera(center: .seattle, next: GeoPoint.seattle.moved(bearing: 90, kilometers: 5), date: date)
        _ = desktop.pan(to: camera, span: 180, at: time, offline: true)
        refresh(moving: true)
        #expect(field(full) === original)
        for map in [full, small] {
            let layers = try #require(map.sublayers)
            let tiles = try #require(layers.firstIndex { $0.name == "SkyAbove.evergreen" })
            let lights = try #require(layers.firstIndex { $0.name == "SkyAbove.christmasBokeh" })
            #expect(tiles < lights)
            #expect(layers[tiles].animation(forKey: "pan") != nil)
            #expect(layers[lights].animation(forKey: "pan") == nil)
            #expect(layers[lights].sublayers?.contains { $0.animation(forKey: "bloom") != nil } == true)
        }

        desktop.setCovered(true)
        #expect(field(full) == nil)
        refresh(moving: true)
        #expect(field(full) == nil)
        #expect(field(small) != nil)
        preview.suspended = true
        preview.clearTraffic()
        #expect(field(small) == nil)

        desktop.setCovered(false)
        refresh(moving: false)
        let still = try #require(field(full)?.sublayers)
        #expect(still.contains { $0.opacity > 0 })
        #expect(still.allSatisfy { $0.animationKeys()?.isEmpty != false })
        #expect(field(small) == nil)
        refresh(moving: true)
        #expect(field(full)?.sublayers?.contains { $0.animation(forKey: "bloom") != nil } == true)
    }
}
