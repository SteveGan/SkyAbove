import AppKit
import Testing
@testable import SkyAbove

struct ArtworkCameraTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let start = GeoPoint(latitude: 72, longitude: 179.94)
    private let end = GeoPoint(latitude: 72.04, longitude: -179.96)

    private func projected(_ point: GeoPoint, in camera: ArtworkCamera, after time: Double) -> CGPoint {
        let start = camera.map.project(point).applying(camera.transform)
        let end = camera.next.project(point).applying(camera.transform)
        return TrafficLabels.Motion(start: start, end: end, duration: Tracking.animationInterval).point(after: time)
    }

    @Test(arguments: [0.0, 0.24, 0.81, 1.0])
    func markLandsOnTheSameGroundDuringAMovingPreview(fraction: Double) throws {
        let map = try #require(Projection(mercatorCenter: start, size: screen.size, span: 360))
        let next = try #require(Projection(mercatorCenter: end, size: screen.size, span: 360))
        let crop = CGAffineTransform(translationX: -27, y: 19).scaledBy(x: 0.42, y: 0.42)
        let camera = ArtworkCamera(map: map, next: next, transform: crop)
        let shore = start.moved(bearing: 53, kilometers: 96)
        let time = fraction * Tracking.animationInterval
        let recovered = camera.coordinate(at: projected(shore, in: camera, after: time), after: time)
        #expect(recovered.distance(to: shore) < 1e-7)
    }

    @Test func pinnedStarLeavesItsEarlierStardustBehind() throws {
        let map = try #require(Projection(mercatorCenter: start, size: screen.size, span: 360))
        let next = try #require(Projection(mercatorCenter: end, size: screen.size, span: 360))
        let camera = ArtworkCamera(map: map, next: next)
        let old = camera.coordinate(at: map.origin, after: 0)
        let fresh = camera.coordinate(at: map.origin, after: Tracking.animationInterval)
        #expect(old == start)
        #expect(fresh == end)
        let previous = next.project(old)
        #expect(previous.x < map.origin.x)
        #expect(previous.y < map.origin.y)
        #expect(map.origin.x - previous.x < 20)
    }

    @Test func offsetScreenAndSpanAgreeDuringAnInterpolatedMove() throws {
        let neighbor = CGRect(x: 1440, y: -310, width: 720, height: 1220)
        let canvas = screen.union(neighbor)
        func view(_ center: GeoPoint, _ frame: CGRect) throws -> Projection {
            try #require(Projection(spanning: center, anchor: screen, viewport: frame, span: 640))
        }
        let combined = try ArtworkCamera(map: view(start, canvas), next: view(end, canvas))
        let shift = CGAffineTransform(translationX: neighbor.minX - canvas.minX, y: neighbor.minY - canvas.minY)
        let local = try ArtworkCamera(map: view(start, neighbor), next: view(end, neighbor), transform: shift)
        let seam = CGPoint(x: screen.maxX - canvas.minX, y: screen.midY - canvas.minY)
        let time = 0.43 * Tracking.animationInterval
        let place = combined.coordinate(at: seam, after: time)
        let samePlace = local.coordinate(at: seam, after: time)
        #expect(place.distance(to: samePlace) < 1e-7)
        let point = projected(place, in: local, after: time)
        #expect(hypot(point.x - seam.x, point.y - seam.y) < 1e-7)
    }

    @MainActor
    @Test(.timeLimit(.minutes(1)))
    func firstLiveSampleIncludesBothSatellitePositions() async throws {
        _ = NSApplication.shared
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let satellite = Satellite(id: "1", label: "Test", epoch: date, orbit: orbit)
        let current = try #require(satellite.position(at: date))
        let future = try #require(satellite.position(at: date.addingTimeInterval(Tracking.animationInterval)))
        let desktop = Desktop(frame: CGRect(x: 0, y: 0, width: 320, height: 200), scale: 1)
        desktop.window.alphaValue = 0
        defer { desktop.close() }
        let atlas = try MapData()
        let settings = Preferences(span: 180, mapStyle: .christmas)
        await withCheckedContinuation { done in
            desktop.reload(atlas: atlas, center: current, settings: settings, appearance: MapAppearance(settings.mapStyle),
                           allowNetwork: false) { done.resume() }
        }
        #expect(desktop.artwork?.style == .christmas)
        let map = try #require(desktop.map)
        let markers = desktop.refresh(at: date, animated: true, fadeChanges: true, flights: [],
                                      satellites: [satellite], settings: settings)
        let marker = try #require(markers.first)
        #expect(marker.point == map.project(current))
        #expect(marker.destination == map.project(future))
    }
}
