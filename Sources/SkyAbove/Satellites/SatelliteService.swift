import Foundation
import os

actor SatelliteService {
    static let interval: TimeInterval = 6 * 60 * 60
    private(set) var warning: String?

    var refreshDate: Date? {
        guard let lastSuccess, lastSuccess.date.addingTimeInterval(Self.interval) > now() else { return nil }
        return lastSuccess.date.addingTimeInterval(Self.interval)
    }

    private let cacheURL: URL
    private let ownsCache: Bool
    private var legacyURL: URL? {
        cacheURL.lastPathComponent.hasSuffix(".csv.lz4") ? cacheURL.deletingPathExtension() : nil
    }

    private let download: @Sendable () async throws -> (Data, Int)
    private let now: @Sendable () -> Date
    private var inFlight: SharedDownload?
    private var blocked: SatelliteError?
    private var lastSuccess: (date: Date, catalog: [Satellite])?
    private var searchFallback: (date: Date, result: Result<[Satellite], Error>)?

    init(cacheURL: URL? = nil,
         now: @escaping @Sendable () -> Date = { .now },
         download: @escaping @Sendable () async throws -> (Data, Int) = SatelliteService.request) {
        self.cacheURL = cacheURL ?? URL.cachesDirectory.appending(path: "SkyAbove/active.csv.lz4")
        self.ownsCache = cacheURL == nil
        self.now = now
        self.download = download
    }

    /// The cancellation handler can run off this actor. Retire the download
    /// synchronously so a quick re-enable cannot join a cancelled request.
    private struct SharedDownload: Sendable {
        let task: Task<[Satellite], Error>
        private let waiters = OSAllocatedUnfairLock(initialState: 1)

        func join() -> Bool {
            waiters.withLock { count in
                guard count > 0 else { return false }
                count += 1
                return true
            }
        }

        func cancelWaiter() {
            let last = waiters.withLock { count in
                count -= 1
                return count == 0
            }
            if last { task.cancel() }
        }
    }

    func fetch() async throws -> [Satellite] {
        try Task.checkCancellation()
        if let lastSuccess, (0..<Self.interval).contains(now().timeIntervalSince(lastSuccess.date)) {
            return lastSuccess.catalog
        }
        let request: SharedDownload
        if let inFlight, inFlight.join() {
            request = inFlight
        } else {
            request = SharedDownload(task: Task { try await load() })
            inFlight = request
        }
        let result = await withTaskCancellationHandler {
            await request.task.result
        } onCancel: {
            request.cancelWaiter()
        }
        if inFlight?.task == request.task { inFlight = nil }
        try Task.checkCancellation()
        return try result.get()
    }

    /// During typing, a failed refresh should not retry the download or
    /// decompress a stale cache on every key. Normal map refreshes bypass this.
    func catalogForSearch() async throws -> [Satellite] {
        try Task.checkCancellation()
        if inFlight == nil, let searchFallback, (0..<30).contains(now().timeIntervalSince(searchFallback.date)) {
            return try searchFallback.result.get()
        }
        return try await fetch()
    }

    private func load() async throws -> [Satellite] {
        try Task.checkCancellation()
        searchFallback = nil
        let date = now()
        if let cached = try readCache(at: date, requireFresh: true) {
            lastSuccess = cached
            warning = nil
            return cached.catalog
        }

        do {
            try Task.checkCancellation()
            if let blocked { throw blocked }
            let (data, status) = try await download()
            try Task.checkCancellation()
            guard status == 200 else { throw SatelliteError.httpStatus(status) }
            let catalog = try SatelliteCatalog.decode(data, at: date)
            try Task.checkCancellation()
            warning = nil
            do {
                try writeCache(data)
            } catch {
                try Task.checkCancellation()
                warning = "Couldn’t save the satellite catalog for the next launch."
            }
            lastSuccess = (date, catalog)
            return catalog
        } catch {
            try Task.checkCancellation()
            // Stop on an HTTP error or malformed response. Never hammer the provider.
            if let failure = error as? SatelliteError { blocked = failure }
            warning = error.localizedDescription
            if let cached = try readCache(at: date, requireFresh: false) {
                searchFallback = (now(), .success(cached.catalog))
                return cached.catalog
            }
            searchFallback = (now(), .failure(error))
            throw error
        }
    }

    /// Read a pre-upgrade CSV in place. Its original timestamp determines
    /// freshness, and a failed refresh can still use its unexpired orbits.
    private func readCache(at date: Date, requireFresh: Bool) throws -> (date: Date, catalog: [Satellite])? {
        for url in [cacheURL, legacyURL].compactMap({ $0 }) {
            try Task.checkCancellation()
            guard let saved = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  !requireFresh || (0..<Self.interval).contains(date.timeIntervalSince(saved)) else { continue }
            do {
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                let csv = url.pathExtension == "lz4" ? try (bytes as NSData).decompressed(using: .lz4) as Data : bytes
                let catalog = try SatelliteCatalog.decode(csv, at: date)
                try Task.checkCancellation()
                return (saved, catalog)
            } catch {
                // Corrupt or expired files can fall through to the other format.
                try Task.checkCancellation()
            }
        }
        return nil
    }

    private func writeCache(_ csv: Data) throws {
        let bytes = cacheURL.pathExtension == "lz4" ? try (csv as NSData).compressed(using: .lz4) as Data : csv
        try Task.checkCancellation()
        let files = FileManager.default
        try files.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: cacheURL, options: .atomic)

        // Only retire our own old cache after the compressed replacement commits.
        if ownsCache, let legacyURL, (try? legacyURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            try? files.removeItem(at: legacyURL)
        }
    }

    private static func request() async throws -> (Data, Int) {
        guard let url = URL(string: "https://celestrak.org/NORAD/elements/gp.php?GROUP=active&FORMAT=csv")
        else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("SkyAbove/1.0 (macOS; regional satellite wallpaper)", forHTTPHeaderField: "User-Agent")
        request.setValue("gzip, br", forHTTPHeaderField: "Accept-Encoding")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: StopRedirects())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http.statusCode)
    }

    /// CelesTrak treats a redirect as a signal that the configured endpoint needs review.
    private final class StopRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            nil
        }
    }
}
