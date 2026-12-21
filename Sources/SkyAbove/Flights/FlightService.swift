import Foundation

actor FlightService {
    static let interval: TimeInterval = 15
    typealias Download = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    enum LookupError: LocalizedError {
        case cooldown

        var errorDescription: String? {
            "Flight searches are temporarily paused by adsb.fi. Try again later."
        }
    }

    struct Poll: Sendable {
        let flights: [Flight]
        let nextRefresh: ContinuousClock.Instant
        fileprivate let url: URL?
        var partialFailure = false

        /// Reopening the same rounded region must not advance the refresh
        /// deadline or restore an observation past its original lifetime.
        func reused(for request: URLRequest, at instant: ContinuousClock.Instant, date: Date) -> Poll? {
            guard instant < nextRefresh, url == request.url else { return nil }
            return Poll(flights: currentFlights(at: date), nextRefresh: nextRefresh, url: url,
                        partialFailure: partialFailure)
        }

        fileprivate func currentFlights(at date: Date) -> [Flight] {
            func isCurrent(_ flight: Flight) -> Bool {
                (-5...Flight.lifetime).contains(date.timeIntervalSince(flight.observedAt))
            }
            return flights.allSatisfy(isCurrent) ? flights : flights.filter(isCurrent)
        }
    }

    private var latest = [URLRequest: Poll]()
    private var inFlight = [URLRequest: [AsyncStream<Void>.Continuation]]()
    private let download: Download
    private var nextRequest = ContinuousClock.now
    private var blockedUntil = ContinuousClock.now

    init() {
        // Retain only the parsed result. Polls never read cached response bodies.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        download = { try await session.data(for: $0) }
    }

    init(download: @escaping Download) {
        self.download = download
    }

    func lookup(_ lookup: FlightLookup) async throws -> [Flight] {
        try Task.checkCancellation()
        let request = try Self.request(path: "v2/\(lookup.kind.rawValue)/\(lookup.value)")
        // Searches may run without any region polls. Prune expired queries
        // while keeping the last usable observations for region retries.
        let cutoff = ContinuousClock.now - .seconds(Flight.lifetime)
        latest = latest.filter { $0.value.nextRefresh > cutoff }
        return try await poll(request, matching: lookup).flights
    }

    func fetch(center: GeoPoint, radiusKilometers: Double = .infinity) async throws -> [Flight] {
        try await poll(center: center, radiusKilometers: radiusKilometers).flights
    }

    func poll(center: GeoPoint, radiusKilometers: Double = .infinity) async throws -> Poll {
        try await poll(regions: [TrackingRegion(center: center, radius: radiusKilometers)])
    }

    func poll(regions: [TrackingRegion]) async throws -> Poll {
        try Task.checkCancellation()
        guard !regions.isEmpty, regions.allSatisfy({ $0.center.isValid && $0.radius > 0 }) else {
            throw URLError(.badURL)
        }
        let requests = try TrackingRegion.coalesced(regions, roundingCenters: true).map {
            try Self.request(center: $0.center, radiusKilometers: $0.radius)
        }
        let now = ContinuousClock.now
        // Drop old views, but allow a still-current observation to survive a
        // failed refresh of one of the active regions.
        latest = latest.filter { $0.value.nextRefresh > now || requests.contains($0.key) }
        if requests.count == 1 { return try await poll(requests[0]) }

        // A region returning an HTTP error can put the entire provider on
        // cooldown. Try other regions first on the next pass to avoid starvation.
        let ordered = requests.sorted {
            latest[$0]?.partialFailure != true && latest[$1]?.partialFailure == true
        }
        var results = [Poll]()
        var failure: (any Error)?
        for request in ordered {
            try Task.checkCancellation()
            if let current = latest[request]?.reused(for: request, at: .now, date: .now) {
                results.append(current)
                continue
            }
            // Don't hold a successful response for the duration of a Retry-After.
            guard blockedUntil <= .now else { continue }
            do {
                results.append(try await poll(request))
            } catch {
                try Task.checkCancellation()
                failure = error
                let retry = Poll(flights: latest[request]?.currentFlights(at: .now) ?? [],
                                 nextRefresh: .now + .seconds(Self.interval), url: request.url, partialFailure: true)
                latest[request] = retry
                results.append(retry)
            }
        }
        try Task.checkCancellation()
        guard results.contains(where: { !$0.partialFailure }), let next = results.map(\.nextRefresh).min() else {
            throw failure ?? URLError(.badServerResponse)
        }
        let date = Date.now
        var unique = [String: Flight]()
        for report in results {
            for flight in report.currentFlights(at: date) {
                if let prior = unique[flight.id], prior.observedAt >= flight.observedAt { continue }
                unique[flight.id] = flight
            }
        }
        return Poll(flights: unique.values.sorted { $0.id < $1.id }, nextRefresh: max(next, blockedUntil), url: nil,
                    partialFailure: results.count < requests.count || results.contains(where: \.partialFailure))
    }

    private func poll(_ request: URLRequest, matching lookup: FlightLookup? = nil) async throws -> Poll {
        // Check again after any wait in case another call completed in the meantime.
        while true {
            try Task.checkCancellation()
            if let current = latest[request]?.reused(for: request, at: .now, date: .now) {
                guard !current.partialFailure else { throw URLError(.badServerResponse) }
                return current
            }
            // A server cooldown may last many minutes. An interactive search
            // should report it immediately, even if it began before the 429.
            if lookup != nil, blockedUntil > .now { throw LookupError.cooldown }
            if inFlight[request] != nil {
                // A search and a lost-target retry can request the same hex.
                // Each caller can cancel its wait without cancelling the owner.
                let (finished, signal) = AsyncStream<Void>.makeStream()
                inFlight[request]?.append(signal)
                for await _ in finished {}
                continue
            }
            let earliest = max(nextRequest, blockedUntil)
            guard earliest > .now else { break }
            try await Task.sleep(until: earliest, clock: .continuous)
        }
        inFlight[request] = []
        defer { inFlight.removeValue(forKey: request)?.forEach { $0.finish() } }
        nextRequest = .now + .milliseconds(1_100)
        let (data, response) = try await download(request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let delay = Self.cooldown(for: http, at: .now)
            blockedUntil = max(blockedUntil, .now + .seconds(delay))
            if lookup != nil, http.statusCode == 429 { throw LookupError.cooldown }
            throw URLError(.badServerResponse)
        }
        let feed = try JSONDecoder().decode(FlightFeed.self, from: data)
        let flights = try feed.flights(receivedAt: .now, matching: lookup)
        try Task.checkCancellation()
        let result = Poll(flights: flights, nextRefresh: .now + .seconds(Self.interval), url: request.url)
        latest[request] = result
        return result
    }

    static func request(center: GeoPoint, radiusKilometers: Double) throws -> URLRequest {
        guard center.isValid, radiusKilometers > 0 else { throw URLError(.badURL) }
        let lat = Int(center.latitude.rounded())
        let lon = Int(center.longitude.rounded())
        // Only send whole degrees. Pad for rounding and motion, then round the radius up in 25 NM steps.
        let radius = Int(min(10, ceil((radiusKilometers + 90) / (25 * 1.852)))) * 25
        return try request(path: "v3/lat/\(lat)/lon/\(lon)/dist/\(radius)")
    }

    private static func request(path: String) throws -> URLRequest {
        guard let url = URL(string: "https://opendata.adsb.fi/api/\(path)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("SkyAbove/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func cooldown(for response: HTTPURLResponse, at date: Date) -> TimeInterval {
        let minimum: TimeInterval = (400..<500).contains(response.statusCode) ? 300 : interval
        guard let retry = response.value(forHTTPHeaderField: "Retry-After") else { return minimum }
        if let seconds = Double(retry), seconds >= 0, seconds <= Date.distantFuture.timeIntervalSince(date) {
            return max(minimum, seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return max(minimum, formatter.date(from: retry)?.timeIntervalSince(date) ?? 0)
    }
}
