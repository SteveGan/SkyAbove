import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct TrafficExitTests {
    @Test(.timeLimit(.minutes(1)))
    func fastSatelliteCompletesItsLastMoveBeyondTheDesktopWithoutFading() async throws {
        _ = NSApplication.shared
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let satellite = Satellite(id: "1", label: "EQUATORIAL", epoch: date, orbit: orbit)
        // Animated samples look one second ahead. The first is 3 km inside the east edge.
        let first = try #require(satellite.position(at: date.addingTimeInterval(1)))
        let center = first.moved(bearing: 270, kilometers: 87)
        let settings = Preferences(span: 180, placeNames: false)
        let size = CGSize(width: 2160, height: 320)
        let map = try #require(Projection(mercatorCenter: center, size: size, span: Double(settings.span)))
        let end = map.project(try #require(satellite.position(at: date.addingTimeInterval(2))))
        try #require(map.project(first).x < size.width - Sprite.width / 2)
        try #require(end.x > size.width + Sprite.width / 2)

        let image = try #require(Canvas.image(size: size, scale: 1) { _ in })
        let desktop = Desktop(frame: map.bounds, scale: 1, imagery: AppleImagery { _, _, _ in image })
        desktop.window.alphaValue = 0
        defer { desktop.close() }
        let atlas = try MapData()
        await withCheckedContinuation { completion in
            desktop.reload(atlas: atlas, center: center, settings: settings, appearance: MapAppearance(.satellite),
                           allowNetwork: true) { completion.resume() }
        }
        try #require(desktop.mapState == .ready)

        func refresh(_ seconds: Double) -> [Marker] {
            desktop.refresh(at: date.addingTimeInterval(seconds), animated: true, fadeChanges: true,
                            flights: [], satellites: [satellite], settings: settings, mediaTime: 100 + seconds)
        }
        CATransaction.begin()
        defer { CATransaction.commit() }
        try #require(refresh(0).count == 1)
        let overlay = try #require(desktop.window.contentView?.layer?.sublayers?.last)
        let group = try #require(overlay.sublayers?.first)
        #expect(overlay.masksToBounds)
        #expect(refresh(1).isEmpty)
        #expect(group.superlayer === overlay)
        #expect(group.opacity == 1)
        let fade = group.animation(forKey: "opacity") as? CABasicAnimation
        #expect(fade?.toValue as? Float != 0)
        let move = try #require(group.animation(forKey: "position") as? CABasicAnimation)
        #expect(move.fromValue as? CGPoint == map.project(first))
        #expect(move.toValue as? CGPoint == end)
        #expect(move.duration == 1)
        #expect(refresh(2).isEmpty)
        #expect(group.superlayer == nil)
    }
}
