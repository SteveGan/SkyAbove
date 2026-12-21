import Foundation
import Testing
@testable import SkyAbove

struct FlightTests {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    private func decode(_ json: String, at date: Date) throws -> [Flight] {
        try JSONDecoder().decode(FlightFeed.self, from: Data(json.utf8)).flights(receivedAt: date)
    }

    @Test func usesGroundTrackAndPositionAge() throws {
        let reports = """
        {"now":1700000000000,"ac":[
          {"hex":"123abc","flight":"TEST101  ","lat":0,"lon":179.99,"alt_baro":30000,
           "gs":360,"track":90,"true_heading":75,"seen_pos":1.5,"seen":0.1}
        ]}
        """
        let flights = try decode(reports, at: epoch.addingTimeInterval(2))
        let flight = try #require(flights.first)
        #expect(flight.label == "TEST101")
        #expect(flight.shape == .unknown)
        #expect(flight.heading == 90)
        #expect(flight.observedAt == epoch.addingTimeInterval(-1.5))

        let forward = try #require(flight.position(at: flight.observedAt.addingTimeInterval(10)))
        #expect(abs(flight.origin.distance(to: forward) - 1.852) < 0.00001)
        #expect(forward.longitude < -179)
        let behind = try #require(flight.position(at: flight.observedAt.addingTimeInterval(-10)))
        #expect(behind.longitude < flight.origin.longitude)
        #expect(flight.position(at: flight.observedAt.addingTimeInterval(61)) == nil)
    }

    @Test(arguments: [
        (#""t":"B407","category":"A1""#, AircraftShape.helicopter),
        (#""t":" r66 ","category":"A1""#, .helicopter),
        (#""t":"A109","category":"A1""#, .helicopter),
        (#""t":"R44""#, .helicopter),
        (#""t":"C172","category":"A3""#, .small),
        (#""t":"PC12","category":null"#, .small),
        (#""t":"B738","category":"A2""#, .large),
        (#""t":"A21N","category":{}"#, .large),
        (#""category":"A1""#, .small),
        (#""t":"ZZZZ","category":" a2 ""#, .small),
        (#""category":"A3""#, .large),
        (#""category":"A4""#, .large),
        (#""category":"A5""#, .large),
        (#""t":42,"category":"A7""#, .helicopter),
        (#""t":[],"category":false"#, .unknown),
        (#""type":"B738","category":"A0""#, .unknown),
        (#""t":"B407X","category":"A6""#, .unknown),
        (#""category":"B1""#, .unknown)
    ])
    func choosesShapeFromTypeThenCategory(fields: String, expected: AircraftShape) throws {
        let reports = """
        {"now":1700000000000,"ac":[
          {"hex":"123abc","flight":"TEST101  ","lat":48,"lon":-122,"alt_baro":2100,
           "gs":120,"track":80,"seen_pos":1,\(fields)}
        ]}
        """
        let flights = try decode(reports, at: epoch)
        let flight = try #require(flights.first)
        #expect(flight.shape == expected)
        #expect(flight.label == "TEST101")
    }

    @Test func ignoresIneligibleRowsAndKeepsLatestReport() throws {
        let reports = """
        {"now":1700000000000,"ac":[
          {"hex":"abc123","flight":"  ","lat":1,"lon":2,"gs":300,"track":45,"seen_pos":1,"alt_baro":34000},
          {"hex":"abc123","lat":1,"lon":1,"gs":300,"track":45,"seen_pos":2,"alt_baro":34000},
          {"hex":"def123","lat":1,"lon":1,"gs":10,"track":10,"seen_pos":1,"alt_baro":"ground"},
          {"hex":"abc456","lat":91,"lon":1,"gs":300,"track":45,"seen_pos":1,"alt_baro":34000},
          {"hex":"abc789","lat":1,"lon":1,"gs":300,"track":45,"seen_pos":59,"alt_baro":34000},
          {"hex":"def456","lat":1,"lon":1,"gs":300,"track":361,"seen_pos":1,"alt_baro":34000},
          {"hex":"def789","lat":1,"lon":1,"gs":-1,"track":45,"seen_pos":1,"alt_baro":34000},
          {"hex":"abc111","t":"C172","lat":1,"lon":1,"gs":0,"track":45,"seen_pos":1,"alt_baro":1000},
          {"hex":"abc222","t":"R44","lat":1,"lon":1,"gs":0,"track":45,"seen_pos":1,"alt_baro":"ground"},
          {"hex":"abc333","category":"A7","lat":1,"lon":1,"gs":-1,"track":45,"seen_pos":1,"alt_baro":1000},
          {},null,"malformed"
        ]}
        """
        let flights = try decode(reports, at: epoch.addingTimeInterval(2))
        #expect(flights.map(\.label) == ["ABC123"])
        #expect(flights.first?.origin == GeoPoint(latitude: 1, longitude: 2))
    }

    @Test(arguments: [-6.0, 61.0])
    func rejectsOutOfDateSnapshots(age: TimeInterval) {
        #expect(throws: URLError.self) {
            try decode(#"{"now":1700000000000,"ac":[]}"#, at: epoch.addingTimeInterval(age))
        }
    }

    @Test func sendsOnlyCoarseCoordinatesAndCapsRadius() throws {
        let request = try FlightService.request(center: .seattle, radiusKilometers: .infinity)
        #expect(request.url?.absoluteString == "https://opendata.adsb.fi/api/v3/lat/48/lon/-122/dist/250")
        let nearby = try FlightService.request(center: .seattle, radiusKilometers: 50)
        #expect(nearby.url?.lastPathComponent == "100")
        #expect(throws: URLError.self) {
            try FlightService.request(center: GeoPoint(latitude: .nan, longitude: 0), radiusKilometers: 100)
        }
    }

    @Test func respectsRetryAfterAndBacksOffForClientErrors() throws {
        let url = try #require(URL(string: "https://example.com/"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil,
                                                   headerFields: ["Retry-After": "1200"]))
        #expect(FlightService.cooldown(for: response, at: epoch) == 1_200)
        let forbidden = try #require(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil))
        #expect(FlightService.cooldown(for: forbidden, at: epoch) == 300)
        let unavailable = try #require(HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil,
            headerFields: ["Retry-After": "Tue, 14 Nov 2023 22:14:20 GMT"]))
        #expect(FlightService.cooldown(for: unavailable, at: epoch) == 60)
    }

    @Test func rejectsNonSuccessBeforeReadingPayload() async {
        let service = FlightService { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil))
            return (Data(), response)
        }
        await #expect(throws: URLError(.badServerResponse)) {
            try await service.fetch(center: .seattle)
        }
    }
}
