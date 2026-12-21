import Foundation
import Testing
@testable import SkyAbove

struct FollowFlightReportsTests {
    private let origin = GeoPoint(latitude: 0, longitude: 0)
    private let date = Date(timeIntervalSince1970: 1_797_502_052)

    private func map(east: Double = 0) throws -> Projection {
        try #require(Projection(mercatorCenter: origin.moved(bearing: 90, kilometers: east),
                                size: CGSize(width: 1_500, height: 900), span: 1_000))
    }

    private func plane(_ id: String, west: Double, observed: Double = 0) -> Flight {
        Flight(id: id, label: "DUP", heading: 0, observedAt: date.addingTimeInterval(observed),
               origin: origin.moved(bearing: 270, kilometers: west), speedKnots: 350)
    }

    @Test func satellitePanKeepsVisibleAircraftOutsideTheNewQueryUntilOriginalExpiry() throws {
        let neighbor = plane("abc123", west: 370)
        let gone = plane("def456", west: 440)
        var batch = FollowFlightReports()
        batch.update([neighbor, gone], tracking: [], views: [try map()], at: date)
        // A satellite traveling east at 7 km/s moves 105 km between polls.
        let view = try map(east: 105)
        let time = date.addingTimeInterval(15)
        let point = try #require(neighbor.position(at: time))
        #expect(point.distance(to: GeoPoint(latitude: 0, longitude: 1)) > 250 * 1.852)
        #expect(view.bounds.contains(view.project(point)))
        batch.update([], tracking: [], views: [view], at: time)
        #expect(batch.visible(following: nil).isEmpty)
        #expect(batch.following == [neighbor])
        let marker = try #require(Marker.samples(at: time, map: view, flights: batch.following,
                                                  satellites: [], animated: true, nextMap: view).first)
        #expect(marker.point != marker.destination)
        for seconds in [30.0, 45, 60] {
            batch.update([], tracking: [], views: [view], at: date.addingTimeInterval(seconds))
            #expect(batch.following == [neighbor])
        }
        batch.update([], tracking: [], views: [view], at: date.addingTimeInterval(60.01))
        #expect(batch.following.isEmpty)
    }

    @Test func overlappingViewsUseTheNewestReportOnceAndFixedViewsUseOnlyThePoll() throws {
        let views = try [map(east: 800), map(), map(east: 15)]
        let target = plane("abc123", west: 900)
        let neighbor = plane("def456", west: 20)
        let stale = plane(neighbor.id, west: 30, observed: -5)
        let fresh = plane(neighbor.id, west: 10, observed: 30)
        var batch = FollowFlightReports()
        batch.update([target, neighbor], tracking: [target.id], views: views, at: date)
        batch.update([stale], tracking: [target.id], views: views, at: date.addingTimeInterval(15))
        #expect(batch.visible(following: FollowTarget(flight: target)) == [neighbor, target])
        #expect(batch.visible(following: nil) == [stale, target])
        batch.update([fresh], tracking: [target.id], views: views, at: date.addingTimeInterval(30))
        #expect(batch.following == [fresh, target])
        batch.update([], tracking: [], views: [], at: date.addingTimeInterval(31))
        #expect(batch.following.isEmpty)
        #expect(batch.current.isEmpty)
    }

    @Test func selectingARetainedNeighborSurvivesChangingTrackingRegions() throws {
        let neighbor = plane("abc123", west: 40)
        let other = plane("def456", west: 60)
        let view = try map()
        var batch = FollowFlightReports()
        batch.update([neighbor, other], tracking: [], views: [view], at: date)
        batch.update([], tracking: [], views: [view], at: date.addingTimeInterval(15))
        try #require(batch.current.isEmpty)
        let target = FollowTarget(flight: neighbor)
        let selected = try #require(batch.following.first { $0.id == target.rawID })
        batch.acceptTarget(selected)
        batch.discardNeighbors()
        #expect(batch.following == [neighbor])
        let now = date.addingTimeInterval(16)
        let camera = try #require(target.sample(at: now, animated: true, flights: batch.following, satellites: []))
        #expect(camera.center == neighbor.position(at: now))
    }
}
