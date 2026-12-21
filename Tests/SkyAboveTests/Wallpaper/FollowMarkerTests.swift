import AppKit
import Testing
@testable import SkyAbove

struct FollowMarkerTests {
    private let date = Date(timeIntervalSince1970: 1_797_502_052)
    private let size = CGSize(width: 1_200, height: 720)
    private var flight: Flight {
        Flight(id: "abc123", label: "FLY", heading: 90, observedAt: date,
               origin: GeoPoint(latitude: 0, longitude: 179.999), speedKnots: 480)
    }

    private func view(_ center: GeoPoint?) throws -> Projection {
        let center = try #require(center)
        return try #require(Projection(mercatorCenter: center, size: size, span: 180))
    }

    @Test func crossingDateLineKeepsHeadingAndPansOtherTraffic() throws {
        let map = try view(flight.origin)
        let next = try view(flight.position(at: date.addingTimeInterval(Tracking.animationInterval)))
        try #require(next.center.longitude < -179)
        let hovering = Flight(id: "def456", label: "HELI", heading: 180, observedAt: date,
                              origin: flight.origin.moved(bearing: 0, kilometers: 10), speedKnots: 0)
        let markers = Marker.samples(at: date, map: map, flights: [flight, hovering], satellites: [],
                                     animated: true, nextMap: next, focusedID: "a" + flight.id)
        try #require(markers.count == 2)
        let target = markers[0]
        #expect(target.point == map.origin)
        #expect(target.destination == next.origin)
        #expect(target.duration == Tracking.animationInterval)
        #expect(abs(target.rotation + .pi / 2) < 0.0001)
        #expect(target.correctedDestination(from: .zero) == next.origin)
        let other = markers[1]
        #expect(other.rotation == -.pi)
        #expect(other.destination == next.project(hovering.origin))
        #expect((0...2).contains(other.point.x - other.destination.x))
    }

    @Test @MainActor func switchingTargetsDiscardsRetainedMotionOnDesktopAndPreview() throws {
        let old = try view(flight.origin.moved(bearing: 90, kilometers: 10))
        let map = try view(flight.origin)
        let next = try view(flight.position(at: date.addingTimeInterval(Tracking.animationInterval)))
        let before = try #require(Marker.samples(at: date, map: old, flights: [flight],
                                                 satellites: [], animated: true).first)
        let after = try #require(Marker.samples(at: date, map: map, flights: [flight],
                                                satellites: [], animated: true, nextMap: next).first)
        for transform in [CGAffineTransform.identity, .init(scaleX: 0.4, y: 0.4)] {
            let parent = CALayer()
            parent.bounds = map.bounds.applying(transform)
            let layer = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
            let time = CACurrentMediaTime()
            layer.update([before.transformed(by: transform)], labels: false, at: time)
            let icon = try #require(parent.sublayers?.first?.sublayers?.first)
            try #require(icon.animation(forKey: "position") != nil)
            layer.update([after.transformed(by: transform)], labels: false, at: time + 0.2,
                         sharedStarts: [before.id: before.point.applying(transform)])
            #expect(icon.position == map.origin.applying(transform))
            #expect(icon.animation(forKey: "position") == nil)
        }
    }

    @Test func expiringFlightStaysAtItsLastSampleUntilRemoved() throws {
        let time = date.addingTimeInterval(Flight.lifetime - 0.5)
        let map = try view(flight.position(at: time))
        let marker = try #require(Marker.samples(at: time, map: map, flights: [flight], satellites: [],
                                                 animated: true, nextMap: map).first)
        #expect(marker.point == map.origin)
        #expect(marker.destination == map.origin)
        #expect(Marker.samples(at: time.addingTimeInterval(1), map: map, flights: [flight],
                               satellites: [], animated: true, nextMap: map).isEmpty)
    }

    @Test @MainActor func spanFollowsTheAnchorDisplayAcrossTheDateLine() throws {
        let frame = CGRect(origin: .zero, size: size)
        let left = DisplayInfo(id: "A", name: "Left", frame: frame, scale: 2)
        let right = DisplayInfo(id: "B", name: "Right", frame: frame.offsetBy(dx: size.width, dy: 0), scale: 1)
        let layout = SpanLayout(displays: [left, right], anchor: frame, sizes: [:])
        let nextCenter = try #require(flight.position(at: date.addingTimeInterval(Tracking.animationInterval)))
        let span = try #require(SpanningTraffic(layout: layout, center: flight.origin, span: 180))
        let next = try #require(SpanningTraffic(layout: layout, center: nextCenter, span: 180))
        let sample = span.sample(at: date, mediaTime: 100, desktops: [], previewIDs: [], settings: Preferences(),
                                 animated: true, flights: [flight], satellites: [], nextMap: next.map)
        let marker = try #require(sample.markers.first)
        try #require(span.focus != span.map.origin)
        for point in [marker.point, marker.destination] {
            #expect(hypot(point.x - span.focus.x, point.y - span.focus.y) < 0.0001)
        }
    }

    @Test @MainActor func satelliteTrackAndHoverPanUnderThePinnedIcon() throws {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15.499, eccentricity: 0.0007,
                                                inclination: 51.63, node: 116, perigee: 137,
                                                anomaly: 302, bStar: 0.0001))
        let satellite = Satellite(id: "25544", label: "ISS", epoch: date, orbit: orbit)
        let map = try view(satellite.position(at: date))
        let next = try view(satellite.position(at: date.addingTimeInterval(Tracking.animationInterval)))
        let parent = CALayer()
        parent.bounds = map.bounds
        let layer = SatelliteTrackLayer(parent: parent, scale: 1, color: 0x69f3ea, lightExplore: false)
        for animated in [true, false] {
            let marker = try #require(Marker.samples(at: date, map: map, flights: [], satellites: [satellite],
                                                     animated: animated, nextMap: animated ? next : map).first)
            #expect(marker.point == map.origin)
            #expect(marker.destination == map.origin)
            let motion = TrafficLabels.Motion(start: marker.point, end: marker.destination, duration: marker.duration)
            let track = try #require(marker.groundTrack?(motion))
            let end = animated ? map.project(next.center) : map.origin
            #expect(abs(end.x + track.cameraOffset.x - map.origin.x) < 0.0001)
            #expect(abs(end.y + track.cameraOffset.y - map.origin.y) < 0.0001)
            layer.update(track, at: 100)
            #expect((layer.group.animation(forKey: "transform") != nil) == animated)
            #expect(layer.hitArea(at: 100 + marker.duration)?.contains(map.origin) == true)
        }
    }
}
