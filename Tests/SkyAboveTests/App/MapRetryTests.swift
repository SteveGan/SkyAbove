import AppKit
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct MapRetryTests {
    private struct Retry: Sendable {
        let delay: Duration
        let timer = AsyncStream<Void>.makeStream()
        let finished = AsyncStream<Bool>.makeStream()

        func fire() { timer.continuation.finish() }

        func wasCancelled() async -> Bool {
            var result = finished.stream.makeAsyncIterator()
            return await result.next() == true
        }
    }

    private func withModel(
        displays: Int = 1,
        load: @escaping @MainActor (Int) async throws -> Void,
        _ test: @MainActor (AppModel, AsyncStream<Retry>) async throws -> Void
    ) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false, placeNames: false).save(to: defaults)
        let frame = CGRect(x: 0, y: 0, width: 400, height: 250)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let screens = (0..<displays).map { index in
            let rect = frame.offsetBy(dx: CGFloat(index) * frame.width, dy: 0)
            let desktop = Desktop(frame: rect, scale: 1, imagery: AppleImagery { _, _, _ in
                try await load(index)
                return image
            })
            desktop.window.alphaValue = 0
            return desktop
        }
        let retries = AsyncStream<Retry>.makeStream()
        defer { retries.continuation.finish() }
        let model = try AppModel(atlas: MapData(), defaults: defaults,
                                 location: LocationSource(manager: TestLocationManager()),
                                 makeDesktops: { screens }, mapRetryWait: { delay in
            let retry = Retry(delay: delay)
            retries.continuation.yield(retry)
            for await _ in retry.timer.stream {}
            retry.finished.continuation.yield(Task.isCancelled)
            retry.finished.continuation.finish()
            try Task.checkCancellation()
        })
        defer { model.stop() }
        model.setOnline(true)
        model.resetScreens()
        try await test(model, retries.stream)
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        while !ready() {
            try Task.checkCancellation()
            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = ready() } onChange: { signal.finish() }
            for await _ in changes {}
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func retriesBackOffUntilSuccessAndManualRetryBypassesTheNextWait() async throws {
        var requests = 0
        try await withModel(load: { _ in
            requests += 1
            if requests <= 5 || requests == 7 { throw URLError(.timedOut) }
        }) { model, retries in
            var pending = retries.makeAsyncIterator()
            for (index, seconds) in [2, 5, 10, 30, 30].enumerated() {
                let retry = try #require(await pending.next())
                #expect(retry.delay == .seconds(seconds))
                #expect(requests == index + 1)
                #expect(model.canRetryImagery)
                if index == 0 { #expect(model.mapError == nil) }
                else { #expect(model.mapError != nil) }
                retry.fire()
            }
            try await waitUntil { model.previewMap != nil }
            #expect(requests == 6)
            #expect(model.mapError == nil)
            #expect(model.canRetryImagery == false)

            model.settings.mapStyle = .explore
            let next = try #require(await pending.next())
            #expect(next.delay == .seconds(2))
            #expect(model.mapError == nil)
            model.retryImagery()
            next.fire()
            #expect(await next.wasCancelled())
            try await waitUntil { model.previewMap?.style == .explore }
            #expect(requests == 8)
            #expect(model.canRetryImagery == false)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func failingDisplayRetriesWhileAnotherDisplayIsStillLoading() async throws {
        let started = AsyncStream<Void>.makeStream()
        let blocked = AsyncStream<Void>.makeStream()
        defer { blocked.continuation.finish() }
        var requests = [0, 0]
        try await withModel(displays: 2, load: { index in
            requests[index] += 1
            if index == 0, requests[0] <= 2 { throw URLError(.timedOut) }
            if index == 1, requests[1] == 1 {
                started.continuation.finish()
                for await _ in blocked.stream {}
                #expect(Task.isCancelled == false)
                throw URLError(.timedOut)
            }
        }) { model, retries in
            for await _ in started.stream {}
            var pending = retries.makeAsyncIterator()
            let retry = try #require(await pending.next())
            #expect(retry.delay == .seconds(2))
            retry.fire()
            let firstDisplay = try #require(await pending.next())
            #expect(firstDisplay.delay == .seconds(5))
            #expect(model.loadingMap)
            #expect(requests == [2, 1])
            blocked.continuation.finish()
            let secondDisplay = try #require(await pending.next())
            #expect(secondDisplay.delay == .seconds(2))
            firstDisplay.fire()
            try await waitUntil { model.previewMap != nil }
            #expect(requests == [3, 1])
            secondDisplay.fire()
            try await waitUntil { !model.loadingMap && !model.canRetryImagery }
            #expect(requests == [3, 2])
            #expect(model.mapError == nil)
        }
    }

    enum Pause: CaseIterable { case sleep, offline, wallpaperOff }

    @Test(.timeLimit(.minutes(1)), arguments: Pause.allCases)
    func pausingCancelsThePendingRetry(_ pause: Pause) async throws {
        var requests = 0
        try await withModel(load: { _ in
            requests += 1
            throw URLError(.timedOut)
        }) { model, retries in
            var pending = retries.makeAsyncIterator()
            let retry = try #require(await pending.next())
            switch pause {
            case .sleep: model.setSleeping(true)
            case .offline: model.setOnline(false)
            case .wallpaperOff: model.settings.wallpaperEnabled = false
            }
            retry.fire()
            #expect(await retry.wasCancelled())
            #expect(model.canRetryImagery == false)
            #expect(requests == 1)
        }
    }
}
