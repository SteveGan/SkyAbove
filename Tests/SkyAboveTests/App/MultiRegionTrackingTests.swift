import Foundation
import Testing
@testable import SkyAbove

struct MultiRegionTrackingTests {
    private static let seattle = TrackingRegion(center: .seattle, radius: 50)
    private static let tokyo = TrackingRegion(center: GeoPoint(latitude: 35.68, longitude: 139.69), radius: 100)

    private static func response(_ request: URLRequest, seen: Int, label: String,
                                 status: Int = 200) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let http = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        let json = """
        {"now":\(Date.now.timeIntervalSince1970 * 1_000),"ac":[
          {"hex":"abc","flight":"\(label)","lat":48,"lon":-122,"alt_baro":30000,"gs":360,"track":90,"seen_pos":\(seen)},
          {"hex":"\(label)","lat":48,"lon":-122,"alt_baro":30000,"gs":360,"track":90,"seen_pos":0}
        ]}
        """
        return (Data(json.utf8), http)
    }

    @Test func coalescesRoundedFlightCentersWithoutRoundingSatelliteSearches() async throws {
        let larger = TrackingRegion(center: GeoPoint(latitude: 47.65, longitude: -122.32), radius: 180)
        let regions = [Self.seattle, larger, Self.seattle]
        #expect(TrackingRegion.coalesced(regions, roundingCenters: false) == [Self.seattle, larger])
        let expected = try FlightService.request(center: larger.center, radiusKilometers: larger.radius)
        try await confirmation("one query for the larger radius", expectedCount: 1) { downloaded in
            let service = FlightService { request in
                downloaded()
                #expect(request.url == expected.url)
                return try Self.response(request, seen: 0, label: "B")
            }
            let result = try await service.poll(regions: regions)
            #expect(!result.partialFailure)
            let reused = try await service.poll(center: larger.center, radiusKilometers: larger.radius)
            #expect(result.nextRefresh == reused.nextRefresh)
        }
    }

    @Test func mergesNewestReportsAndKeepsEachDeadlineAcrossReordering() async throws {
        try await confirmation("each rounded URL once", expectedCount: 2) { downloaded in
            let service = FlightService { request in
                downloaded()
                let first = request.url?.path.contains("/lat/48/") == true
                return try Self.response(request, seen: first ? 0 : 20, label: first ? "A" : "B")
            }
            let first = try await service.poll(regions: [Self.seattle])
            let combined = try await service.poll(regions: [Self.seattle, Self.tokyo])
            #expect(!combined.partialFailure)
            #expect(combined.nextRefresh == first.nextRefresh)
            #expect(combined.flights.map(\.id) == ["A", "B", "abc"])
            #expect(combined.flights.last?.label == "A")
            let reordered = try await service.poll(regions: [Self.tokyo, Self.seattle])
            #expect(reordered.flights == combined.flights)
            #expect(reordered.nextRefresh == first.nextRefresh)
            let second = try await service.poll(regions: [Self.tokyo])
            #expect(second.nextRefresh > first.nextRefresh)
            #expect(second.flights.map(\.id) == ["B", "abc"])
        }
    }

    @Test func aTransportFailureDoesNotHideAnotherScreenOrRetryOnEveryRestart() async throws {
        try await confirmation("one failed and one successful request", expectedCount: 2) { downloaded in
            let service = FlightService { request in
                downloaded()
                if request.url?.path.contains("/lat/48/") == true { throw URLError(.timedOut) }
                return try Self.response(request, seen: 0, label: "B")
            }
            let first = try await service.poll(regions: [Self.seattle, Self.tokyo])
            #expect(first.partialFailure)
            #expect(first.flights.map(\.id) == ["B", "abc"])
            let next = try await service.poll(regions: [Self.seattle, Self.tokyo])
            #expect(next.partialFailure)
            #expect(next.nextRefresh == first.nextRefresh)
            #expect(next.flights == first.flights)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func providerCooldownAppliesToAllRegionsWithoutDelayingValidReports() async throws {
        let third = TrackingRegion(center: GeoPoint(latitude: 0, longitude: 0), radius: 50)
        try await confirmation("skip the third region during cooldown", expectedCount: 2) { downloaded in
            let service = FlightService { request in
                downloaded()
                let limited = request.url?.path.contains("/lat/36/") == true
                return try Self.response(request, seen: 0, label: "A", status: limited ? 429 : 200)
            }
            let start = ContinuousClock.now
            let first = try await service.poll(regions: [Self.seattle, Self.tokyo, third])
            #expect(first.partialFailure)
            #expect(first.nextRefresh >= start + .seconds(300))
            #expect(first.flights.map(\.id) == ["A", "abc"])
            let second = try await service.poll(regions: [third, Self.seattle])
            #expect(second.partialFailure)
            #expect(second.nextRefresh == first.nextRefresh)
            #expect(second.flights == first.flights)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellationStopsTheBatchEvenWhenTheTransportReturnsNormally() async throws {
        let (started, start) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        await confirmation("cancel before requesting the second region", expectedCount: 1) { downloaded in
            let service = FlightService { request in
                downloaded()
                start.finish()
                for await _ in pending {}
                return try Self.response(request, seen: 0, label: "A")
            }
            let task = Task { try await service.poll(regions: [Self.seattle, Self.tokyo]) }
            for await _ in started {}
            task.cancel()
            release.finish()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test func satelliteRegionsUseOneSampleDateAndPreserveGlobalPriority() async throws {
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        func satellite(_ id: String, anomaly: Double) throws -> Satellite {
            let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                    inclination: 0, node: 0, perigee: 0, anomaly: anomaly, bStar: 0))
            return Satellite(id: id, label: "Test", epoch: date, orbit: orbit)
        }
        let first = try satellite("1", anomaly: 0)
        let station = try satellite(Satellite.issID, anomaly: 80)
        let distant = try satellite("3", anomaly: 180)
        let origin = try #require(first.position(at: date))
        let other = try #require(station.position(at: date))
        let regions = [
            TrackingRegion(center: origin, radius: 20),
            TrackingRegion(center: origin.moved(bearing: 90, kilometers: 100), radius: 20),
            TrackingRegion(center: other, radius: 20)
        ]
        let result = await Tracking.nearby([first, station, distant], regions: regions, at: date)
        #expect(result.map(\.id) == [Satellite.issID, first.id])
    }
}
