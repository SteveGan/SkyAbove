import Foundation
import Testing
@testable import SkyAbove

struct TrafficRecoveryTests {
    private let now = Date(timeIntervalSince1970: 1_797_502_052)
    private let origin = GeoPoint(latitude: 0, longitude: 0)

    private func recovery(after hold: TimeInterval = 30) throws -> DesktopMotion.RecoveryDates {
        var motion = DesktopMotion()
        for time in stride(from: 0.0, to: hold, by: 0.5) {
            motion.advance(.spaces, at: time)
        }
        motion.advance(.endSpaces, at: hold)
        return try #require(motion.recoveryDates(at: now, mediaTime: hold))
    }

    private func view(_ center: GeoPoint) throws -> Projection {
        try #require(Projection(mercatorCenter: center, size: CGSize(width: 1_200, height: 800), span: 30))
    }

    private func flight(age: TimeInterval) -> Flight {
        Flight(id: "1", label: "TEST", heading: 90, observedAt: now.addingTimeInterval(-age),
               origin: origin, speedKnots: 450)
    }

    private func satellite(age: TimeInterval = 0) throws -> Satellite {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        return Satellite(id: "2", label: "TEST", epoch: now.addingTimeInterval(-age), orbit: orbit)
    }

    @Test(arguments: [5.0, 15.0, 30.0])
    func freshFlightUsesTheHeldPositionAndEachViewsPredictionInterval(hold: TimeInterval) throws {
        let dates = try recovery(after: hold)
        // A newer report can arrive while the user's fingers are still down.
        let report = flight(age: 0)
        let held = try #require(report.position(at: now.addingTimeInterval(-hold)))
        let map = try view(held)
        let marker = try #require(Marker.samples(at: now, map: map, flights: [report], satellites: [],
                                                animated: true, recoveryDates: dates).first)
        let predicted = try #require(report.position(at: dates.prediction(after: Tracking.flightLookAhead)))
        #expect(marker.point == map.project(held))
        #expect(marker.destination == map.project(predicted))
        #expect(marker.duration == Tracking.flightLookAhead)
        let ahead = CGPoint(x: marker.point.x + 12, y: marker.point.y)
        #expect(marker.correctedDestination(from: ahead).x > ahead.x)

        let target = FollowTarget(flight: report)
        let camera = try #require(target.sample(at: now, animated: true, flights: [report], satellites: [],
                                               recoveryDates: dates))
        #expect(camera.date == now)
        #expect(camera.center == held)
        #expect(camera.next == report.position(at: dates.next))
        let moving = try #require(Marker.samples(at: now, map: map, flights: [report], satellites: [],
                                                animated: true, nextMap: map, recoveryDates: dates).first)
        #expect(moving.point == map.origin)
        #expect(moving.destination == map.project(camera.next))
    }

    @Test func fastSatelliteStartsAtTheHeldPositionEvenWhenItsNextPointIsBeyondTheResetDistance() throws {
        let dates = try recovery()
        let object = try satellite()
        let held = try #require(object.position(at: dates.current))
        let map = try view(held)
        let marker = try #require(Marker.samples(at: now, map: map, flights: [], satellites: [object],
                                                animated: true, recoveryDates: dates).first)
        let camera = try #require(FollowTarget(satellite: object).sample(at: now, animated: true,
                                                                       flights: [], satellites: [object], recoveryDates: dates))
        #expect(camera.center == held)
        #expect(camera.next == object.position(at: dates.next))
        #expect(marker.point == map.project(held))
        #expect(marker.destination == map.project(camera.next))
        #expect(abs(marker.destination.x - marker.point.x) > Tracking.positionResetDistance)
    }

    @Test func recoveryKeepsFlightExpiryAndPredictionLimitsOnTheLiveClock() throws {
        let dates = try recovery()
        let report = flight(age: Flight.lifetime - 0.5)
        let map = try view(origin)
        let marker = try #require(Marker.samples(at: now, map: map, flights: [report], satellites: [],
                                                animated: true, recoveryDates: dates).first)
        #expect(marker.duration == 0.5)
        let end = try #require(report.position(at: dates.prediction(after: 0.5)))
        #expect(marker.destination == map.project(end))
        let camera = try #require(FollowTarget(flight: report).sample(at: now, animated: true,
                                                                    flights: [report], satellites: [], recoveryDates: dates))
        #expect(camera.next == camera.center)
        let expired = flight(age: Flight.lifetime + 1)
        #expect(Marker.samples(at: now, map: map, flights: [expired], satellites: [],
                               animated: true, recoveryDates: dates).isEmpty)
        #expect(FollowTarget(flight: expired).sample(at: now, animated: true, flights: [expired],
                                                    satellites: [], recoveryDates: dates) == nil)
    }

    @Test func recoveryDoesNotReviveAnExpiredOrbit() throws {
        let dates = try recovery()
        let object = try satellite(age: Satellite.maximumAge + 1)
        let held = try #require(object.position(at: dates.current))
        let map = try view(held)
        #expect(Marker.samples(at: now, map: map, flights: [], satellites: [object],
                               animated: true, recoveryDates: dates).isEmpty)
        #expect(FollowTarget(satellite: object).sample(at: now, animated: true, flights: [],
                                                      satellites: [object], recoveryDates: dates) == nil)
    }
}
