import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct FollowHandoffTests {
    private let date = Date(timeIntervalSince1970: 1_797_502_052)
    private let size = CGSize(width: 1_512, height: 982)

    private func satellite() throws -> Satellite {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15.499, eccentricity: 0.0007,
                                                inclination: 51.63, node: 116, perigee: 137,
                                                anomaly: 302, bStar: 0.0001))
        return Satellite(id: "25544", label: "ISS", epoch: date, orbit: orbit)
    }

    private func map(_ center: GeoPoint) throws -> Projection {
        try #require(Projection(mercatorCenter: center, size: size, span: 1_000))
    }

    @Test(arguments: [1.999, 2.0, 3.0, 5.0], [true, false])
    func missedFramesResumeAtTheLastEndpoint(gap: Double, followingOrbit: Bool) throws {
        let sat = try satellite()
        let center = try #require(sat.position(at: date))
        let plane = Flight(id: "1", label: "ONE", heading: 90, observedAt: date,
                           origin: center.moved(bearing: 90, kilometers: 100), speedKnots: 440)
        let target = followingOrbit ? FollowTarget(satellite: sat) : FollowTarget(flight: plane)
        let first = try #require(target.sample(at: date, animated: true, flights: [plane], satellites: [sat]))
        let session = FollowSession(target: target, camera: first)
        let parent = CALayer()
        parent.bounds.size = size
        let layer = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        var clock = DesktopMotion()
        let start = CACurrentMediaTime()
        func draw(_ elapsed: Double) throws {
            let time = start + elapsed
            let now = date.addingTimeInterval(elapsed)
            clock.sampleFollow(ObjectIdentifier(session), at: now, mediaTime: time)
            let recovery = clock.recoveryDates(at: now, mediaTime: time)
            let raw = try #require(target.sample(at: now, animated: true, flights: [plane],
                                                 satellites: [sat], recoveryDates: recovery))
            session.update(raw, at: now, continuingIn: try map(raw.center), recovering: recovery != nil)
            let markers = try Marker.samples(at: now, map: map(session.camera.center), flights: [plane],
                                             satellites: [sat], animated: true, nextMap: map(session.camera.next),
                                             focusedID: target.id, recoveryDates: recovery)
            layer.update(markers, labels: false, at: time, focusedID: target.id)
        }
        func positions(_ elapsed: Double) -> [String: CGPoint] {
            var result = [String: CGPoint]()
            layer.collectPositions(at: start + elapsed, into: &result)
            return result
        }
        try draw(0)
        let end = positions(1)
        try #require(end.count == 2)
        #expect(positions(gap) == end)
        try draw(gap)
        #expect(session.camera.center == first.next)
        #expect(positions(gap) == end)
        #expect(positions(gap + 1) != end)
        for tick in 1...14 { try draw(gap + Double(tick)) }
        let live = try #require(target.sample(at: date.addingTimeInterval(gap + 14), animated: true,
                                              flights: [plane], satellites: [sat]))
        #expect(session.camera.center.distance(to: live.center) < 0.001)
    }

    @Test func repeatedStallsStayBoundedAndLongAbsencesUseLiveTime() {
        var clock = DesktopMotion()
        let layer = CALayer()
        for t in stride(from: 0.0, through: 120, by: 2) {
            clock.sampleFollow(ObjectIdentifier(layer), at: date.addingTimeInterval(t), mediaTime: t)
            #expect(clock.lag(at: t) < Tracking.followContinuityWindow)
        }
        clock.sampleFollow(ObjectIdentifier(layer), at: date.addingTimeInterval(240), mediaTime: 122)
        #expect(clock.lag(at: 122) == 0)
    }

    @Test func nearbyReacquisitionPansWithoutRewindingOtherTraffic() throws {
        let sat = try satellite()
        let target = FollowTarget(satellite: sat)
        func sample(_ offset: Double) throws -> FollowCamera {
            try #require(target.sample(at: date.addingTimeInterval(offset), animated: true,
                                       flights: [], satellites: [sat]))
        }
        let initial = try sample(0)
        let session = FollowSession(target: target, camera: initial)
        session.update(nil, at: date.addingTimeInterval(1))
        session.update(nil, at: date.addingTimeInterval(10))
        let held = session.camera.center
        var last = held
        for second in 11...14 {
            let current = try sample(Double(second))
            session.update(current, at: current.date, continuingIn: try map(current.center))
            #expect(session.lost == false)
            #expect(session.camera.center == last)
            #expect(last.distance(to: session.camera.next) < 40)
            last = session.camera.next
        }
        #expect(try session.camera.center == sample(14).center)
        session.update(nil, at: date.addingTimeInterval(15))
        let later = try sample(125)
        session.update(later, at: later.date, continuingIn: try map(later.center))
        #expect(session.camera.center == later.center)
    }

    @Test func enteringFollowKeepsVisibleMarkersThroughAnEarlyPoll() throws {
        let sat = try satellite()
        let target = FollowTarget(satellite: sat)
        let initial = try #require(target.sample(at: date, animated: true, flights: [], satellites: [sat]))
        let home = initial.center.moved(bearing: 270, kilometers: 200)
        let plane = Flight(id: "1", label: "ONE", heading: 90, observedAt: date, origin: home, speedKnots: 400)
        let session = FollowSession(target: target, camera: initial, enteringFrom: home)
        let view = try map(home)
        let parent = CALayer()
        parent.bounds = view.bounds
        let layer = TrafficLayer(parent: parent, scale: 2, palette: .pacific, style: .christmas)
        let start = CACurrentMediaTime()
        let fixed = Marker.samples(at: date, map: view, flights: [plane], satellites: [sat], animated: true, restoring: true)
        layer.update(fixed, labels: false, at: start)
        for elapsed in [0.0, 0.25, 1.25] {
            let now = date.addingTimeInterval(elapsed)
            let raw = try #require(target.sample(at: now, animated: true, flights: [plane], satellites: [sat]))
            session.update(raw, at: now, continuingIn: try map(raw.center))
            let markers = try Marker.samples(at: now, map: map(session.camera.center), flights: [plane],
                                             satellites: [sat], animated: true, nextMap: map(session.camera.next),
                                             focusedID: target.id, centering: session.centering)
            var before = [String: CGPoint](), after = [String: CGPoint]()
            layer.collectPositions(at: start + elapsed, into: &before)
            layer.update(markers, labels: false, at: start + elapsed, focusedID: target.id)
            layer.collectPositions(at: start + elapsed, into: &after)
            #expect(before.count == 2)
            #expect(before == after)
            #expect(session.centering == (elapsed < 1))
            #expect((after[target.id] == view.origin) == (elapsed > 1))
        }
    }
}
