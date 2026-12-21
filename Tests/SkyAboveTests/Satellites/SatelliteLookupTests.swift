import Foundation
import os
import Testing
@testable import SkyAbove

struct SatelliteLookupTests {
    private static let epoch = Date(timeIntervalSince1970: 1_797_502_052)
    private static let sample: Data = {
        let header = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT"
        let entries = [
            ("A MISSION", 125544), ("STARLINK-25544", 61100), ("ISS (ZARYA)", 25544),
            ("STARLINK-100", 61000), ("FLOCK", 90004), ("FLOCK", 90003), ("", 90000)
        ]
        let rows = entries.map { name, id in
            "\(name),2026-123A,2026-12-17T10:07:32.000000,15.499,.0007,51.63,116,137,302,0,U,\(id),999,60007,.0001,0,0"
        }
        return Data(([header] + rows).joined(separator: "\r\n").utf8)
    }()
    private let cache = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func namesAndNumbersShareTheMapCatalogAndRankExactMatchesFirst() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        try await confirmation("One catalog download") { downloaded in
            let service = SatelliteService(cacheURL: cache, now: { Self.epoch }) {
                downloaded()
                return (Self.sample, 200)
            }
            async let map = service.fetch()
            async let names = service.search("  iss ", at: Self.epoch)
            let (catalog, hits) = try await (map, names)
            #expect(catalog.count == 7)
            #expect(hits.map(\.id) == ["25544", "125544"])
            let numbers = try await service.search("25544", at: Self.epoch)
            #expect(numbers.map(\.id) == ["25544", "125544", "61100"])
            let explicit = try await service.search("norad   25544", at: Self.epoch)
            #expect(explicit.map(\.id) == ["25544", "125544"])
            #expect(try await service.search("unknown", at: Self.epoch).isEmpty)
        }
    }

    @Test func watchlistLookupIgnoresVisibilityAndKeepsDistinctOrbits() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let service = SatelliteService(cacheURL: cache, now: { Self.epoch }) { (Self.sample, 200) }
        var exact = try #require(TrafficSubscription(kind: .satellite, value: "  flock "))
        exact.isHidden = true
        let duplicates = try await service.matches(exact, at: Self.epoch)
        #expect(duplicates.map(\.id) == ["90003", "90004"])
        let name = try #require(TrafficSubscription(kind: .satellite, value: "iss"))
        #expect(try await service.matches(name, at: Self.epoch).map(\.id) == ["25544"])
        var pattern = try #require(TrafficSubscription(kind: .satellite, value: #"^starlink-\d+$"#, isRegex: true))
        pattern.isHidden = true
        let satellites = try await service.matches(pattern, at: Self.epoch)
        #expect(satellites.map(\.id) == ["61000", "61100"])
        let id = try #require(TrafficSubscription(kind: .satellite, value: "9000", isRegex: true))
        #expect(try await service.matches(id, at: Self.epoch).isEmpty)
    }

    @Test func cachedEntriesExpireEvenBetweenDownloads() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let service = SatelliteService(cacheURL: cache, now: { Self.epoch }) { (Self.sample, 200) }
        let rule = try #require(TrafficSubscription(kind: .satellite, value: "ISS"))
        let edge = Self.epoch.addingTimeInterval(Satellite.maximumAge)
        #expect(try await service.search("25544", at: edge).count == 3)
        #expect(try await service.search("25544", at: edge.addingTimeInterval(1)).isEmpty)
        #expect(try await service.matches(rule, at: edge.addingTimeInterval(1)).isEmpty)
    }

    @Test func emptySearchAndAircraftRulesSkipTheCatalog() async throws {
        let service = SatelliteService(cacheURL: cache, now: { Self.epoch }) {
            Issue.record("Unexpected satellite request")
            throw URLError(.notConnectedToInternet)
        }
        let flight = try #require(TrafficSubscription(kind: .flight, value: "ISS"))
        #expect(try await service.search(" \t\n", at: Self.epoch).isEmpty)
        #expect(try await service.matches(flight, at: Self.epoch).isEmpty)
    }

    @Test func failedRefreshReusesFallbackWhileTypingButAllowsMapRetry() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        try Self.sample.write(to: cache)
        let stale = Self.epoch.addingTimeInterval(-SatelliteService.interval)
        try FileManager.default.setAttributes([.modificationDate: stale], ofItemAtPath: cache.path)
        try await confirmation("Initial refresh and a subsequent map retry", expectedCount: 2) { requested in
            let service = SatelliteService(cacheURL: cache, now: { Self.epoch }) {
                requested()
                throw URLError(.timedOut)
            }
            #expect(try await service.search("is", at: Self.epoch).count == 2)
            try FileManager.default.removeItem(at: cache)
            #expect(try await service.search("iss", at: Self.epoch).count == 2)
            await #expect(throws: URLError(.timedOut)) { try await service.fetch() }
            await #expect(throws: URLError(.timedOut)) { try await service.search("25544", at: Self.epoch) }
        }
    }

    @Test func transientSearchFailureExpiresAfterTypingStops() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let clock = OSAllocatedUnfairLock(initialState: Self.epoch)
        let service = SatelliteService(cacheURL: cache, now: { clock.withLock { $0 } }) {
            guard clock.withLock({ $0 }) > Self.epoch else { throw URLError(.timedOut) }
            return (Self.sample, 200)
        }
        await #expect(throws: URLError(.timedOut)) { try await service.search("is", at: Self.epoch) }
        clock.withLock { $0.addTimeInterval(29) }
        await #expect(throws: URLError(.timedOut)) { try await service.search("iss", at: Self.epoch) }
        clock.withLock { $0.addTimeInterval(1) }
        #expect(try await service.search("25544", at: Self.epoch).first?.id == "25544")
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelledSearchDoesNotBlockANewQuery() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        let (started, start) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        let service = SatelliteService(cacheURL: cache, now: { Self.epoch }) {
            start.finish()
            for await _ in pending {}
            return (Self.sample, 200)
        }
        let query = Task { try await service.search("is", at: Self.epoch) }
        for await _ in started {}
        query.cancel()
        release.finish()
        await #expect(throws: CancellationError.self) { try await query.value }
        #expect(try await service.search("iss", at: Self.epoch).first?.id == "25544")
    }
}
