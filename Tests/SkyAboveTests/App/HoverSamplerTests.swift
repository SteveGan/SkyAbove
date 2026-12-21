import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct HoverSamplerTests {
    @Test(.timeLimit(.minutes(1)))
    func movementWakesAnIdleSamplerAndDeadlinesKeepItAwake() async throws {
        _ = NSApplication.shared
        var point = CGPoint.zero
        let sampler = HoverSampler { point }
        defer { sampler.stop() }
        let samples = AsyncStream<CGPoint>.makeStream()
        defer { samples.continuation.finish() }
        var count = 0
        sampler.start { p in
            samples.continuation.yield(p)
            count += 1
            return count == 3 ? 0.01 : nil
        }
        var iterator = samples.stream.makeAsyncIterator()
        #expect(await iterator.next() == .zero)
        try #require(sampler.isWaitingForMovement)
        point = CGPoint(x: 1, y: 2)
        sampler.pointerMoved()
        sampler.pointerMoved()
        #expect(sampler.isWaitingForMovement == false)
        for _ in 0..<3 { #expect(await iterator.next() == point) }
        #expect(sampler.isWaitingForMovement)
        #expect(count == 4)
        sampler.stop()
        #expect(sampler.isRunning == false)
        #expect(sampler.isWaitingForMovement == false)
    }

    @Test func disablingCancelsAQueuedEventBeforeRestart() async {
        _ = NSApplication.shared
        let sampler = HoverSampler { .zero }
        defer { sampler.stop() }
        var calls = 0
        sampler.start { _ in calls += 1; return nil }
        sampler.pointerMoved()
        sampler.stop()
        sampler.start { _ in calls += 1; return nil }
        await Task.yield()
        #expect(calls == 2)
        #expect(sampler.isWaitingForMovement)
    }
}
