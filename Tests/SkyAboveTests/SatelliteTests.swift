import Foundation
import Testing
@testable import SkyAbove

struct SatelliteTests {
    // U.S. Space Command GP elements via Space-Track.org and CelesTrak.
    // Positions evaluated at 2026-12-17 10:07:32 UTC.
    private static let evaluation = Date(timeIntervalSince1970: 1_797_502_052)
    private static let header = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT"
    private static let rows = [
        "CALSPHERE 1,1964-063C,2026-12-16T17:59:24.676224,13.76798674,.00280235,90.2244,76.0249,101.9616,357.0869,0,U,900,999,9654,.42605193E-3,.43E-5,0",
        "ISS (ZARYA),1998-067A,2026-12-16T20:51:56.045088,15.49902583,.00070561,51.6312,115.9453,136.8403,223.3140,0,U,25544,999,60007,.10688616E-3,.563E-4,0",
        "STARLINK-34344,2025-112P,2026-12-16T23:50:34.524096,16.16568244,.00010002,97.2793,38.3006,291.8971,68.2210,0,U,64159,999,8625,.53760025E-2,.4755156E-1,.97378557E-1",
        "STARLINK-38356,2026-197C,2026-12-16T16:58:29.608032,15.30406809,.00016565,70.0036,243.1340,260.1371,99.9617,0,U,100504,999,1751,.26636494E-3,.7733E-4,0"
    ]
    private static let sample = Data(([header] + rows).joined(separator: "\r\n").utf8)

    // Reference values from Python sgp4 2.27 (WGS-72), GMST and WGS-84.
    // The one-meter tolerance measures numerical agreement, not tracking accuracy.
    @Test("Ground tracks agree with an independent SGP4 implementation to within one meter",
          arguments: [
            ("900", -9.781341264374, 18.065720780121),
            ("25544", -19.548938281903, 71.503690253713),
            ("64159", -21.896822846249, 163.769613149904),
            ("100504", -22.604533548454, -5.360383425674)
          ])
    func referenceTrack(id: String, latitude: Double, longitude: Double) throws {
        let records = try SatelliteCatalog.decode(Self.sample, at: Self.evaluation)
        let object = try #require(records.first { $0.id == id })
        let point = try #require(object.position(at: Self.evaluation))
        #expect(point.distance(to: GeoPoint(latitude: latitude, longitude: longitude)) < 0.001)
    }

    @Test("The working set excludes distant objects and prioritizes space stations")
    func nearby() throws {
        let records = try SatelliteCatalog.decode(Self.sample, at: Self.evaluation)
        let center = GeoPoint(latitude: -19.55, longitude: 71.5)
        let close = Satellite.nearby(in: records, center: center, radiusKM: 20, at: Self.evaluation)
        #expect(close.map(\.label) == ["ISS"])
        let all = Satellite.nearby(in: records, center: center, radiusKM: 21_000, at: Self.evaluation)
        #expect(all.first?.label == "ISS")
        #expect(all.count == 4)
    }

    @Test("Reject stale records at load and during playback")
    func expiration() throws {
        let records = try SatelliteCatalog.decode(Self.sample, at: Self.evaluation)
        let object = try #require(records.first)
        let expired = Self.evaluation.addingTimeInterval(Satellite.maximumAge)
        #expect(object.position(at: expired) == nil)
        #expect(throws: SatelliteError.noCurrentOrbits) {
            try SatelliteCatalog.decode(Self.sample, at: expired)
        }
    }

    @Test("Reject malformed data, deep-space objects, duplicate records and invalid elements")
    func validation() throws {
        let row = try #require(Self.rows.first)
        let invalid = [
            "text",
            row.replacing("13.76798674", with: "1.0"),
            row.replacing(".00280235", with: "NaN"),
            row.replacing("90.2244", with: "181"),
            row.replacing(".42605193E-3", with: "Inf")
        ]
        let data = Data(([Self.header] + invalid + [row, row]).joined(separator: "\n").utf8)
        let decoded = try SatelliteCatalog.decode(data, at: Self.evaluation)
        #expect(decoded.map(\.id) == ["900"])
        #expect(throws: SatelliteError.unreadable) {
            try SatelliteCatalog.decode(Data("invalid".utf8), at: Self.evaluation)
        }
    }

    @Test("Parallel requests share a single download and a restart reuses the valid cache")
    func sharing() async throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = path.appending(path: "active.csv")
        let counter = Downloads()
        let service = SatelliteService(cacheURL: cache, now: { Self.evaluation }) {
            await counter.record()
            return (Self.sample, 200)
        }
        async let left = service.fetch()
        async let right = service.fetch()
        let result = try await (left, right)
        #expect(result.0.count == 4)
        #expect(result.1.count == 4)
        try FileManager.default.setAttributes([.modificationDate: Self.evaluation], ofItemAtPath: cache.path)
        let restart = SatelliteService(cacheURL: cache, now: { Self.evaluation }) {
            await counter.record()
            throw URLError(.notConnectedToInternet)
        }
        let cached = try await restart.fetch()
        #expect(cached.count == 4)
        #expect(await restart.warning == nil)
        #expect(await restart.refreshDate == Self.evaluation.addingTimeInterval(SatelliteService.interval))
        #expect(await counter.count == 1)
    }

    @Test("Cancelling the last caller stops the download and discards late responses",
          .timeLimit(.minutes(1)), arguments: [200, 403])
    func cancelDownload(status: Int) async throws {
        let cache = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let (started, start) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        let counter = Downloads()
        let service = SatelliteService(cacheURL: cache, now: { Self.evaluation }) {
            if await counter.record() == 1 {
                start.finish()
                for await _ in pending {}
                #expect(Task.isCancelled)
                // Simulate a transport returning its response despite cancellation.
                return (Self.sample, status)
            }
            return (Self.sample, 200)
        }
        let request = Task { try await service.fetch() }
        for await _ in started {}
        request.cancel()
        release.finish()
        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(await service.warning == nil)
        #expect(await service.refreshDate == nil)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(try await service.fetch().count == 4)
        #expect(await counter.count == 2)
    }

    @available(macOS 26.0, *)
    @Test("Only callers already sharing a download can keep it alive after cancellation",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func overlappingCalls(joinBeforeCancel: Bool) async throws {
        let cache = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let (started, start) = AsyncStream<CheckedContinuation<Void, Never>>.makeStream()
        defer { start.finish() }
        let counter = Downloads()
        let service = SatelliteService(cacheURL: cache, now: { Self.evaluation }) {
            if await counter.record() == 1 {
                // Hold the old transport open even after it receives cancellation.
                await withCheckedContinuation { start.yield($0) }
                #expect(Task.isCancelled == !joinBeforeCancel)
            }
            return (Self.sample, 200)
        }
        let first = Task { try await service.fetch() }
        var iterator = started.makeAsyncIterator()
        let release = try #require(await iterator.next())
        // Run up to the first suspension on the service actor, so the order of
        // cancellation and registration never depends on scheduler timing.
        func register(on service: isolated SatelliteService) -> Task<[Satellite], Error> {
            Task.immediate { try await service.fetch() }
        }
        if !joinBeforeCancel { first.cancel() }
        let second = await register(on: service)
        if joinBeforeCancel { first.cancel() }
        release.resume()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(try await second.value.count == 4)
        #expect(await counter.count == (joinBeforeCancel ? 1 : 2))
    }

    @Test("HTTP errors pause requests for this session and fall back to recent orbital elements")
    func errorRecovery() async throws {
        let cache = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        try Self.sample.write(to: cache)
        let old = Self.evaluation.addingTimeInterval(-SatelliteService.interval - 1)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: cache.path)
        let counter = Downloads()
        let service = SatelliteService(cacheURL: cache, now: { Self.evaluation }) {
            await counter.record()
            return (Data(), 403)
        }
        let fallback = try await service.fetch()
        #expect(fallback.count == 4)
        #expect(await service.warning?.contains("403") == true)
        try FileManager.default.removeItem(at: cache)
        await #expect(throws: SatelliteError.httpStatus(403)) { try await service.fetch() }
        #expect(await counter.count == 1)
    }

    private actor Downloads {
        private(set) var count = 0
        @discardableResult
        func record() -> Int {
            count += 1
            return count
        }
    }
}
