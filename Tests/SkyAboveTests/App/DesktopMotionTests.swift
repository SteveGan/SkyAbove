import AppKit
import Testing
@testable import SkyAbove

struct DesktopMotionTests {
    @Test(arguments: [DesktopTransitionProbe.Event.overview, .showDesktop, .endShowDesktop])
    func overviewOnlyHoldsDuringTheTransition(event: DesktopTransitionProbe.Event) {
        var motion = DesktopMotion()
        #expect(motion.recoveryDates(at: .now, mediaTime: 0) == nil)
        motion.advance(event, at: 1)
        motion.advance(nil, at: 1.3)
        #expect(motion.isHeld)
        motion.advance(nil, at: 1.4)
        #expect(!motion.isHeld)
        #expect(abs(motion.lag(at: 1.4) - 0.4) < 1e-9)
        #expect(motion.recoveryDates(at: .now, mediaTime: 3.5) == nil)
    }

    @Test func spaceSwitchEndsWithDockCopiesOrTimesOut() {
        var motion = DesktopMotion()
        motion.advance(.endSpaces, at: 0)
        #expect(!motion.isHeld)
        motion.advance(.spaces, at: 1)
        motion.advance(nil, at: 1.8)
        #expect(motion.isHeld)
        motion.advance(.endSpaces, at: 2)
        #expect(!motion.isHeld)
        #expect(motion.lag(at: 2) == 1)
        motion.advance(.spaces, at: 3)
        motion.advance(nil, at: 4.4)
        #expect(!motion.isHeld)
        motion.advance(.spaces, at: 5)
        motion.advance(nil, at: 60)
        #expect(!motion.isHeld)
        #expect(motion.lag(at: 60) == 0)
    }

    @Test func swipeDuringOverviewUsesOneContinuousHold() {
        var motion = DesktopMotion()
        motion.advance(.overview, at: 1)
        motion.advance(.spaces, at: 1.2)
        motion.advance(nil, at: 1.5)
        #expect(motion.heldAt == 1)
        motion.advance(.endSpaces, at: 2)
        #expect(!motion.isHeld)
        #expect(motion.lag(at: 2) == 1)
    }

    @Test func failedQueriesCannotLeaveTheWallpaperFrozen() {
        var motion = DesktopMotion()
        for tick in 0...20 { motion.advance(.spaces, at: Double(tick) / 2) }
        motion.advance(nil, at: 11.1)
        #expect(motion.heldAt == 0)
        let resumed = motion.advance(nil, at: 11.3)
        #expect(resumed == 11.3)
        #expect(!motion.isHeld)
        let duplicate = motion.advance(.endSpaces, at: 11.4)
        #expect(duplicate == nil)
    }

    @Test func delayedScanRetainsASatelliteThatHasLeftTheLiveSearchArea() async throws {
        let date = Date.now
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                               inclination: 86, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let satellite = Satellite(id: "1", label: "Test", epoch: date, orbit: orbit)
        let center = try #require(satellite.position(at: date))
        let region = TrackingRegion(center: center, radius: 10)
        let now = date.addingTimeInterval(30)
        let live = await Tracking.nearby([satellite], regions: [region], at: now)
        #expect(live.isEmpty)
        var motion = DesktopMotion()
        for tick in 0..<30 { motion.advance(.spaces, at: Double(tick)) }
        let delay = motion.displayDelay(at: 30)
        let held = await Tracking.nearby([satellite], regions: [region], displayDelays: [delay], at: now)
        #expect(held.map(\.id) == ["1"])
    }

    @MainActor
    @Test func followCameraResumesMidPanAndPredictsTheSameOrbitAsTheMarker() throws {
        let date = Date.now
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let sat = Satellite(id: "12", label: "Test", epoch: date, orbit: orbit)
        let point = try #require(sat.position(at: date))
        let map = try #require(Projection(mercatorCenter: point, size: CGSize(width: 600, height: 400), span: 500))
        let marker = try #require(Marker.samples(at: date, map: map, flights: [], satellites: [sat]).first)
        let target = FollowTarget(marker)
        let camera = try #require(target.sample(at: date, animated: true, flights: [], satellites: [sat]))
        let session = FollowSession(target: target, camera: camera)
        var motion = DesktopMotion()
        motion.advance(.spaces, at: 0.25)
        motion.advance(.endSpaces, at: 1.25)
        session.resume(after: 1)
        let now = date.addingTimeInterval(1.25)
        let dates = try #require(motion.recoveryDates(at: now, mediaTime: 1.25))
        let next = try #require(target.sample(at: now, animated: true, flights: [], satellites: [sat], recoveryDates: dates))
        session.update(next, at: now, continuingIn: map)
        #expect(session.camera.center == camera.stopped(at: date.addingTimeInterval(0.25)).center)
        let sample = try #require(Marker.samples(at: now, map: map, flights: [], satellites: [sat],
                                                animated: true, recoveryDates: dates).first)
        #expect(sample.destination == map.project(session.camera.next))
    }

    @Test func secondGestureResumesAtDisplayedTimeWithoutRewindingOrRacing() throws {
        var motion = DesktopMotion()
        motion.advance(.spaces, at: 0)
        motion.advance(.endSpaces, at: 1)
        let shown = 1.5 - motion.lag(at: 1.5)
        motion.advance(.overview, at: 1.5)
        motion.advance(nil, at: 2)
        #expect(abs(2 - motion.lag(at: 2) - shown) < 1e-9)
        let date = Date(timeIntervalSinceReferenceDate: 2)
        let dates = try #require(motion.recoveryDates(at: date, mediaTime: 2))
        #expect(abs(dates.current.timeIntervalSinceReferenceDate - shown) < 1e-9)
        #expect(abs(dates.next.timeIntervalSinceReferenceDate - (3 - motion.lag(at: 3))) < 1e-9)
        var previous = shown
        for tick in 1...600 {
            let time = 2 + Double(tick) / 100
            let current = time - motion.lag(at: time)
            #expect((0.009999...0.015001).contains(current - previous))
            previous = current
        }
        #expect(previous == 8)
    }
}
