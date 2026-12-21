import Foundation
import Testing
@testable import SkyAbove

struct FlightPollTests {
    private static func response(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let json = """
        {"now":\(Date.now.timeIntervalSince1970 * 1_000),"ac":[
          {"hex":"abc","lat":48,"lon":-122,"alt_baro":30000,"gs":360,"track":90,"seen_pos":0},
          {"hex":"def","lat":48,"lon":-122,"alt_baro":30000,"gs":360,"track":90,"seen_pos":50}
        ]}
        """
        return (Data(json.utf8), response)
    }

    @Test func restartingWithinOneIntervalReusesOnlyTheSameQueryAndDeadline() async throws {
        try await confirmation("one download during repeated restarts", expectedCount: 1) { download in
            let service = FlightService { request in
                download()
                return try Self.response(request)
            }
            let start = ContinuousClock.now
            let first = try await service.poll(center: .seattle, radiusKilometers: 50)
            #expect(first.nextRefresh >= start + .seconds(15))
            #expect(first.nextRefresh <= ContinuousClock.now + .seconds(15))
            // A small move and zoom still produce the same rounded URL.
            for _ in 0..<5 {
                let second = try await service.poll(center: GeoPoint(latitude: 47.61, longitude: -122.33),
                                                    radiusKilometers: 52)
                #expect(second.flights == first.flights)
                #expect(second.nextRefresh == first.nextRefresh)
            }
        }
    }

    @Test func reuseHonorsObservationAgeRegionRadiusAndDeadline() async throws {
        let service = FlightService { try Self.response($0) }
        let result = try await service.poll(center: .seattle, radiusKilometers: 50)
        let original = try FlightService.request(center: .seattle, radiusKilometers: 50)
        let zoomed = try FlightService.request(center: .seattle, radiusKilometers: 150)
        let moved = try FlightService.request(center: GeoPoint(latitude: 44, longitude: -122), radiusKilometers: 50)
        let reportTime = try #require(result.flights.first?.observedAt)
        let justBefore = result.nextRefresh - .milliseconds(1)
        let date = reportTime.addingTimeInterval(14)
        #expect(result.flights.map(\.id) == ["abc", "def"])
        #expect(result.reused(for: original, at: justBefore, date: date)?.flights.map(\.id) == ["abc"])
        #expect(result.reused(for: original, at: result.nextRefresh, date: date) == nil)
        #expect(result.reused(for: zoomed, at: justBefore, date: date) == nil)
        #expect(result.reused(for: moved, at: justBefore, date: date) == nil)
    }
}
