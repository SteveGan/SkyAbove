import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct FollowContinuityTests {
    private let date = Date(timeIntervalSince1970: 1_797_502_052)
    private let origin = GeoPoint(latitude: 0, longitude: 179.9995)
    private let size = CGSize(width: 1_920, height: 1_080)

    private func view(_ point: GeoPoint, span: Double = 180) throws -> Projection {
        try #require(Projection(mercatorCenter: point, size: size, span: span))
    }

    private func flight(_ id: String, at date: Date, origin: GeoPoint, heading: Double = 90) -> Flight {
        Flight(id: id, label: "DUPLICATE", heading: heading, observedAt: date, origin: origin, speedKnots: 440)
    }

    @Test(arguments: [0.4, 1.05])
    func pollAndLateTickContinueMapAndIconsFromTheDisplayedFrame(elapsed: Double) throws {
        let time = date.addingTimeInterval(elapsed)
        let leader = flight("1", at: date, origin: origin)
        let neighbor = flight("2", at: date, origin: origin.moved(bearing: 270, kilometers: 10))
        let first = [leader, neighbor]
        let initial = try view(origin)
        let target = try #require(Marker.samples(at: date, map: initial, flights: first,
                                                 satellites: []).first.map(FollowTarget.init))
        let before = try #require(target.sample(at: date, animated: true, flights: first, satellites: []))
        let session = FollowSession(target: target, camera: before)
        let reached = before.stopped(at: time).center
        #expect(reached.longitude < -179)
        let second = [
            flight("1", at: time, origin: reached.moved(bearing: 90, kilometers: 0.9), heading: 0),
            flight("2", at: time, origin: neighbor.origin.moved(bearing: 0, kilometers: 0.6))
        ]
        let raw = try #require(target.sample(at: time, animated: true, flights: second, satellites: []))
        session.update(raw, at: time, continuingIn: try view(raw.center))
        let after = session.camera
        #expect(after.center == reached)
        #expect(abs(after.next.distance(to: raw.next) - 0.6) < 0.001)

        func markers(_ camera: FollowCamera, _ reports: [Flight]) throws -> [Marker] {
            try Marker.samples(at: camera.date, map: view(camera.center), flights: reports, satellites: [],
                               animated: true, nextMap: view(camera.next), focusedID: target.id)
        }
        let old = try markers(before, first)
        let new = try markers(after, second)
        try #require(new.count == 2)
        #expect(new[0].point == initial.origin)
        #expect(new[0].destination == initial.origin)
        #expect(abs(new[0].rotation) < 1e-6)
        for transform in [CGAffineTransform.identity, .init(scaleX: 0.4, y: 0.4)] {
            let parent = CALayer()
            parent.bounds = initial.bounds.applying(transform)
            let layer = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
            let start = CACurrentMediaTime()
            layer.update(old.map { $0.transformed(by: transform) }, labels: false, at: start, focusedID: target.id)
            var outgoing = [String: CGPoint]()
            layer.collectPositions(at: start + elapsed, into: &outgoing)
            let revised = new.map { $0.transformed(by: transform) }
            layer.update(revised, labels: false, at: start + elapsed, focusedID: target.id)
            var incoming = [String: CGPoint]()
            layer.collectPositions(at: start + elapsed, into: &incoming)
            #expect(incoming == outgoing)
            let neighborStart = try #require(incoming["a2"])
            #expect(neighborStart != revised[1].point)
            #expect(incoming["a1"] == initial.origin.applying(transform))
            let icons = try #require(parent.sublayers?.first?.sublayers)
            let pinned = try #require(icons.first { $0.position == revised[0].point })
            #expect(pinned.animation(forKey: "position") == nil)
            #expect(pinned.sublayers?.contains { $0.animation(forKey: "transform.rotation.z") != nil } == true)
            var ends = [String: CGPoint]()
            layer.collectPositions(at: start + elapsed + Tracking.animationInterval, into: &ends)
            let end = try #require(ends["a2"])
            #expect(abs((end.y - revised[1].destination.y) / (neighborStart.y - revised[1].point.y) - 2.0 / 3) < 1e-5)
        }

        let lostAt = time.addingTimeInterval(0.3)
        session.update(nil, at: lostAt)
        #expect(session.camera.center == after.stopped(at: lostAt).center)
        #expect(session.camera.next == session.camera.center)
        session.update(raw, at: time, continuingIn: try view(raw.center))
        #expect(session.camera.center == raw.center)
    }

    @Test func lateSatelliteTickUsesTheReachedEndpointAndCatchesUp() throws {
        let before = FollowCamera(center: origin, next: origin.moved(bearing: 90, kilometers: 7), date: date)
        let raw = FollowCamera(center: origin.moved(bearing: 90, kilometers: 7.35),
                               next: origin.moved(bearing: 90, kilometers: 14.35),
                               date: date.addingTimeInterval(1.05))
        let map = try view(raw.center)
        let corrected = raw.continuing(from: before, in: map, aircraft: false)
        #expect(corrected.center == before.next)
        #expect(corrected.next == raw.next)
        let paused = FollowCamera(center: raw.center, next: raw.next, date: date.addingTimeInterval(5))
        #expect(paused.continuing(from: before, in: map, aircraft: false).center == raw.center)
    }

    @Test func groundSpeedLimitIsIndependentOfAPassingSatellite() throws {
        let map = try view(origin)
        let next = try view(origin.moved(bearing: 90, kilometers: 7))
        let aircraft = flight("2", at: date, origin: origin)
        let marker = try #require(Marker.samples(at: date, map: map, flights: [aircraft], satellites: [],
                                                animated: true, nextMap: next, focusedID: "s1").first)
        let displayed = CGPoint(x: marker.point.x + 12, y: marker.point.y)
        let end = marker.correctedDestination(from: displayed)
        let ground = try #require(aircraft.position(at: date.addingTimeInterval(1)))
        let cameraShift = next.project(ground).x - map.project(ground).x
        let forward = map.project(ground).x - marker.point.x
        #expect(end.x < displayed.x)
        #expect(abs(end.x - cameraShift - displayed.x - forward / 2) < 1e-6)
    }

    @Test func zoomOrTargetSwitchDiscardsOldScreenPositions() throws {
        let parent = CALayer()
        parent.bounds = CGRect(origin: .zero, size: size)
        let layer = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let neighbor = flight("2", at: date, origin: origin.moved(bearing: 0, kilometers: 10))
        let start = CACurrentMediaTime()
        for (index, id) in ["a1", "a1", "s1"].enumerated() {
            let map = try view(index == 2 ? origin.moved(bearing: 90, kilometers: 2) : origin,
                               span: index == 0 ? 180 : 360)
            let markers = Marker.samples(at: date, map: map, flights: [neighbor], satellites: [],
                                         animated: true, nextMap: map, focusedID: id)
            let time = start + Double(index)
            layer.update(markers, labels: false, at: time, focusedID: id)
            var positions = [String: CGPoint]()
            layer.collectPositions(at: time, into: &positions)
            #expect(positions["a2"] == markers.first?.point)
        }
    }
}
