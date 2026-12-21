import Foundation
import Testing
@testable import SkyAbove

struct FlightLookupTests {
    @Test(arguments: [
        (" aca123 ", FlightLookup.Kind.callsign), ("ASA-0123", .callsign), ("UAL9", .callsign),
        ("abc123", .hex), (" 461e1a ", .hex), ("123456", .hex),
        ("n123ab", .registration), ("G-ABCD", .registration), ("b-1234", .registration)
    ])
    func suggestsAFieldWithoutForcingIt(input: String, expected: FlightLookup.Kind) {
        #expect(FlightLookup.suggestedKind(for: input) == expected)
        #expect(FlightLookup("ACA123", kind: .hex)?.value == "ACA123")
    }

    @Test(arguments: [
        ("  ", FlightLookup.Kind.callsign), ("X", .callsign), ("ABCDEFGHI", .callsign),
        ("AA\n123", .callsign), ("ABC/123", .callsign), ("ß12", .callsign),
        ("abc", .hex), ("FF00FF,001122", .hex), ("abc12g", .hex), ("~abcd12", .hex),
        ("A-B-C", .registration), ("N-", .registration), ("-ABCD", .registration),
        ("N123?X", .registration), ("12345678901", .registration)
    ])
    func rejectsInvalidOrMultipleQueries(input: String, kind: FlightLookup.Kind) {
        #expect(FlightLookup(input, kind: kind) == nil)
    }

    private static let rows = """
        {"hex":"ABC123","flight":"ASA123 ","r":" g-test ","lat":45,"lon":5,"alt_baro":24000,"gs":410,"track":90,"seen_pos":1},
        {"hex":"abc123","flight":"ASA123","r":"G-TEST","lat":43,"lon":5,"alt_baro":24000,"gs":410,"track":90,"seen_pos":3},
        {"hex":"def012","flight":"ASA0123","lat":48,"lon":9,"alt_baro":30000,"gs":360,"track":90,"seen_pos":0},
        {"hex":"123456","flight":"ASA123","lat":48,"lon":9,"alt_baro":30000,"gs":360,"track":90,"seen_pos":65},
        {"hex":"000111","flight":"ASA123","lat":48,"lon":9,"alt_baro":"ground","gs":10,"track":90,"seen_pos":1},
        {"hex":"aaaaaa","r":false,"lat":48,"lon":9,"alt_baro":4000,"gs":310,"track":90,"seen_pos":0}
        """

    private static func response(_ request: URLRequest, rows: String = "", status: Int = 200,
                                 message: String = "No error") throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let http = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        let json = #"{"now":\#(Date.now.timeIntervalSince1970 * 1_000),"ac":[\#(rows)],"msg":"\#(message)"}"#
        return (Data(json.utf8), http)
    }

    @Test(arguments: [
        (" asa - 0123 ", FlightLookup.Kind.callsign, "callsign/ASA0123", ["abc123", "def012"]),
        (" abc123 ", .hex, "hex/ABC123", ["abc123"]),
        (" g-test ", .registration, "registration/G-TEST", ["abc123"]),
        ("AAAAAA", .callsign, "callsign/AAAAAA", [String]())
    ])
    func sendsOnlyTheSelectedFieldAndReusesTheLatestMatchingReports(
        input: String, kind: FlightLookup.Kind, path: String, ids: [String]
    ) async throws {
        let query = try #require(FlightLookup(input, kind: kind))
        try await confirmation("single download") { download in
            let service = FlightService { request in
                download()
                #expect(request.url?.absoluteString == "https://opendata.adsb.fi/api/v2/\(path)")
                return try Self.response(request, rows: Self.rows)
            }
            let reports = try await service.lookup(query)
            #expect(reports.map(\.id) == ids)
            if let first = reports.first {
                #expect(first.registration == "G-TEST")
                #expect(first.origin.latitude == 45)
            }
            #expect(try await service.lookup(query) == reports)
        }
    }

    @Test func emptyResponsesAreCachedSeparatelyFromRegionPollsAndShareTheirRateLimit() async throws {
        let query = try #require(FlightLookup("ABC123", kind: .hex))
        try await confirmation("one request per endpoint", expectedCount: 2) { download in
            let start = ContinuousClock.now
            let service = FlightService { request in
                download()
                if request.url?.path.contains("/v2/") == true {
                    #expect(ContinuousClock.now >= start + .milliseconds(1_100))
                    return try Self.response(request)
                }
                return try Self.response(request, rows: Self.rows)
            }
            let original = try await service.poll(center: .seattle)
            #expect(original.flights.map(\.id) == ["aaaaaa", "abc123", "def012"])
            #expect(try await service.lookup(query).isEmpty)
            #expect(try await service.poll(center: .seattle).nextRefresh == original.nextRefresh)
            #expect(try await service.lookup(query).isEmpty)
        }
    }

    @Test func distinguishesProviderErrorsFromEmptyResults() async throws {
        let query = try #require(FlightLookup("ABC123", kind: .hex))
        let service = FlightService { try Self.response($0, message: "Error") }
        await #expect(throws: URLError(.badServerResponse)) { try await service.lookup(query) }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func serverCooldownRejectsNewLookupsWithoutWaiting(regionFirst: Bool) async throws {
        let query = try #require(FlightLookup("ABC123", kind: .hex))
        await confirmation("only the initial request reaches the server") { download in
            let service = FlightService { request in
                download()
                return try Self.response(request, status: 429)
            }
            if regionFirst {
                await #expect(throws: URLError(.badServerResponse)) { try await service.poll(center: .seattle) }
            } else {
                await #expect(throws: FlightService.LookupError.cooldown) { try await service.lookup(query) }
            }
            await #expect(throws: FlightService.LookupError.cooldown) { try await service.lookup(query) }
        }
    }

    @Test(.timeLimit(.minutes(1))) func cancelledLookupDropsLateResponses() async throws {
        let query = try #require(FlightLookup("ABC123", kind: .hex))
        let (started, start) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        let service = FlightService { request in
            start.finish()
            for await _ in pending {}
            return try Self.response(request, rows: Task.isCancelled ? Self.rows : "")
        }
        let owner = Task { try await service.lookup(query) }
        for await _ in started {}
        owner.cancel()
        release.finish()
        await #expect(throws: CancellationError.self) { try await owner.value }
        #expect(try await service.lookup(query).isEmpty)
    }

    @available(macOS 26.0, *)
    @Test(.timeLimit(.minutes(1))) func simultaneousSearchAndRetryShareOneDownload() async throws {
        let query = try #require(FlightLookup("ABC123", kind: .hex))
        let (started, start) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        try await confirmation("one in-flight request") { download in
            let service = FlightService { request in
                download()
                start.finish()
                for await _ in pending {}
                return try Self.response(request, rows: Self.rows)
            }
            let owner = Task { try await service.lookup(query) }
            for await _ in started {}
            func join(on service: isolated FlightService) -> Task<[Flight], Error> {
                Task.immediate { try await service.lookup(query) }
            }
            let waiter = await join(on: service)
            let retry = await join(on: service)
            waiter.cancel()
            await #expect(throws: CancellationError.self) { try await waiter.value }
            release.finish()
            let result = try await owner.value
            #expect(result.map(\.id) == ["abc123"])
            #expect(try await retry.value == result)
        }
    }
}
