import Foundation
import Testing
@testable import SkyAbove

struct SatelliteCacheTests {
    private static let now = Date(timeIntervalSince1970: 1_797_502_052)
    private static let sample: Data = {
        let header = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT"
        let orbits = (1...20).map {
            "TEST \($0),2026-123A,2026-12-16T20:51:56.045088,15.499,.0007,51.63,116,137,302,0,U,\($0),999,60007,.0001,0,0"
        }
        return Data(([header] + orbits).joined(separator: "\r\n").utf8)
    }()

    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var legacy: URL { directory.appending(path: "active.csv") }
    private var compressed: URL { legacy.appendingPathExtension("lz4") }

    private func seedLegacy(age: TimeInterval) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.sample.write(to: legacy)
        try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(-age)],
                                              ofItemAtPath: legacy.path)
    }

    @Test func compressedRestartIsLosslessAndPreservesDeadline() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = SatelliteService(cacheURL: compressed, now: { Self.now }) { (Self.sample, 200) }
        let first = try await service.fetch()
        let bytes = try Data(contentsOf: compressed)
        #expect(bytes.count < Self.sample.count)
        #expect(try (bytes as NSData).decompressed(using: .lz4) as Data == Self.sample)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        try FileManager.default.setAttributes([.modificationDate: Self.now], ofItemAtPath: compressed.path)
        let restart = SatelliteService(cacheURL: compressed, now: { Self.now.addingTimeInterval(3_600) }) {
            Issue.record("A fresh LZ4 cache must not trigger another request")
            throw URLError(.notConnectedToInternet)
        }
        let second = try await restart.fetch()
        #expect(second.map(\.id) == first.map(\.id))
        #expect(await restart.refreshDate == Self.now.addingTimeInterval(SatelliteService.interval))
    }

    @Test(arguments: [false, true])
    func freshCSVNeedsNoRewriteOrRequest(corruptCompressedFile: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try seedLegacy(age: 3_600)
        let corrupt = Data("invalid".utf8)
        if corruptCompressedFile {
            try corrupt.write(to: compressed)
            try FileManager.default.setAttributes([.modificationDate: Self.now], ofItemAtPath: compressed.path)
        }
        let service = SatelliteService(cacheURL: compressed, now: { Self.now }) {
            Issue.record("Use the old cache until its original expiry")
            throw URLError(.notConnectedToInternet)
        }
        #expect(try await service.fetch().count == 20)
        #expect(await service.refreshDate == Self.now.addingTimeInterval(SatelliteService.interval - 3_600))
        #expect(try Data(contentsOf: legacy) == Self.sample)
        if corruptCompressedFile {
            #expect(try Data(contentsOf: compressed) == corrupt)
        } else {
            #expect(!FileManager.default.fileExists(atPath: compressed.path))
        }
    }

    @Test func staleCSVSurvivesFailedRefreshAndCustomFilesAreNeverRetired() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try seedLegacy(age: SatelliteService.interval)
        let failed = SatelliteService(cacheURL: compressed, now: { Self.now }) { (Data(), 403) }
        #expect(try await failed.fetch().count == 20)
        #expect(await failed.warning?.contains("403") == true)
        #expect(await failed.refreshDate == nil)
        #expect(!FileManager.default.fileExists(atPath: compressed.path))
        let retry = SatelliteService(cacheURL: compressed, now: { Self.now }) { (Self.sample, 200) }
        #expect(try await retry.fetch().count == 20)
        #expect(FileManager.default.fileExists(atPath: compressed.path))
        #expect(try Data(contentsOf: legacy) == Self.sample)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelledRefreshLeavesLegacyFileUntouched() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try seedLegacy(age: SatelliteService.interval)
        let (started, start) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        let service = SatelliteService(cacheURL: compressed, now: { Self.now }) {
            start.finish()
            for await _ in pending {}
            return (Self.sample, 200)
        }
        let task = Task { try await service.fetch() }
        for await _ in started {}
        task.cancel()
        release.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await service.refreshDate == nil)
        #expect(!FileManager.default.fileExists(atPath: compressed.path))
        #expect(try Data(contentsOf: legacy) == Self.sample)
    }
}
