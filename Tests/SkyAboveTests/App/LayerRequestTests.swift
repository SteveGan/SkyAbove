import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct LayerRequestTests {
    enum Layer: Sendable { case flights, satellites }
    private enum Event: Hashable, Sendable {
        case started(Layer), cancelled(Layer), released(Layer)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [Layer.flights, .satellites, nil])
    func turningOffALayerOrTheWallpaperCancelsTheMatchingDownloads(disabled: Layer?) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = URL.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: cache) }
        Preferences(flights: true, satellites: true, placeNames: false).save(to: defaults)

        let (events, report) = AsyncStream<Event>.makeStream()
        let flights = AsyncStream<Void>.makeStream()
        let satellites = AsyncStream<Void>.makeStream()
        defer {
            flights.continuation.finish()
            satellites.continuation.finish()
            report.finish()
        }

        // Each download waits on its own stream until cancelled or explicitly released.
        @Sendable func download(_ layer: Layer) async throws -> Never {
            report.yield(.started(layer))
            let gate = layer == .flights ? flights.stream : satellites.stream
            for await _ in gate {}
            report.yield(Task.isCancelled ? .cancelled(layer) : .released(layer))
            throw URLError(.timedOut)
        }

        let aircraft = FlightService { _ in try await download(.flights) }
        let orbits = SatelliteService(cacheURL: cache, download: { try await download(.satellites) })
        let frame = CGRect(x: 0, y: 0, width: 400, height: 250)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft,
                                 orbits: orbits, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        model.setOnline(true)
        var iterator = events.makeAsyncIterator()
        let first = try #require(await iterator.next())
        let second = try #require(await iterator.next())
        try #require(Set([first, second]) == [.started(.flights), .started(.satellites)])

        switch disabled {
        case .flights: model.settings.flights = false
        case .satellites: model.settings.satellites = false
        case nil:
            model.settings.wallpaperEnabled = false
            let first = try #require(await iterator.next())
            let second = try #require(await iterator.next())
            #expect(Set([first, second]) == [.cancelled(.flights), .cancelled(.satellites)])
            #expect(model.settings.flights && model.settings.satellites)
            #expect(desktop.window.isVisible == false)
            return
        }
        let disabled = try #require(disabled)
        let cancellation = await iterator.next()
        #expect(cancellation == .cancelled(disabled))
        flights.continuation.finish()
        satellites.continuation.finish()
        let remaining: Layer = disabled == .flights ? .satellites : .flights
        let release = await iterator.next()
        #expect(release == .released(remaining))
    }
}
