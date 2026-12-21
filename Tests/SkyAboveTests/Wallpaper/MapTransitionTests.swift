import AppKit
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct MapTransitionTests {
    private let size = CGSize(width: 480, height: 300)

    private func artwork(_ color: Int) throws -> MapArtwork {
        let image = try #require(Canvas.image(size: size, scale: 1, opaque: true) { context in
            context.setFillColor(color.ink())
            context.fill(CGRect(origin: .zero, size: size))
        })
        return MapArtwork(size: size, background: image, annotations: [], style: .satellite, lightExplore: false)
    }

    private func frost(on layer: CALayer) -> CALayer? {
        layer.sublayers?.first { $0.name == "SkyAbove.mapFrost" }
    }

    private func waitForFrost(on layer: CALayer) async throws -> CALayer {
        let deadline = ContinuousClock.now + .seconds(5)
        while frost(on: layer) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(frost(on: layer))
    }

    @Test func fastChangeDissolvesWithoutFrostAndBufferRefillsKeepTheLayer() throws {
        _ = NSApplication.shared
        let root = CALayer()
        let transition = MapTransition()
        root.addSublayer(transition.map.layer)
        let first = try artwork(0x233C4E)
        let second = try artwork(0x548270)
        transition.display(first)
        let original = transition.map.layer
        transition.wait(over: first)
        transition.display(second)
        let current = transition.map.layer
        #expect(current.contents as AnyObject === second.background)
        #expect(current.opacity == 1)
        #expect(frost(on: original) == nil)
        #expect(frost(on: current) == nil)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == false {
            #expect(original.superlayer === root)
            #expect(original.contents as AnyObject === first.background)
            #expect(original.animation(forKey: "mapFade")?.duration == 0.8)
        }
        transition.display(first, seamless: true)
        #expect(transition.map.layer === current)
        #expect(transition.map.layer.contents as AnyObject === first.background)
        transition.clear()
        #expect(root.sublayers == [current])
        #expect(current.contents == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func slowChangeRevealsThroughOneUnchangedSheetOfGlassEvenWhenRetargeted() async throws {
        _ = NSApplication.shared
        let transition = MapTransition()
        defer { transition.clear() }
        let root = CALayer()
        root.addSublayer(transition.map.layer)
        let dark = try artwork(0x080808)
        let light = try artwork(0xF7F7F7)
        let final = try artwork(0x418393)
        transition.display(dark)
        let original = transition.map.layer
        transition.wait(over: dark)
        let glass = try await waitForFrost(on: original)
        let pixels = try #require(glass.contents as AnyObject?)
        let entrance = glass.animation(forKey: "mapFade")
        transition.display(light)
        let middle = transition.map.layer
        #expect(middle.contents as AnyObject === light.background)
        #expect(frost(on: middle) == nil)
        guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == false else { return }
        let reveal = try #require(original.animation(forKey: "mapFade") as? CABasicAnimation)
        #expect(reveal.duration == 0.8)
        #expect(reveal.fillMode == .backwards)
        #expect(reveal.fromValue as? Float == 1)
        if let entrance {
            #expect(reveal.beginTime >= entrance.beginTime + entrance.duration + 0.099)
        }
        #expect(glass.superlayer === original)
        #expect(glass.opacity == 1)
        transition.wait(over: light)
        #expect(original.opacity == 1)
        transition.display(final)
        #expect(glass.superlayer === original)
        #expect(glass.contents as AnyObject === pixels)
        #expect(transition.map.layer.contents as AnyObject === final.background)
        #expect(frost(on: transition.map.layer) == nil)
        #expect(original.animation(forKey: "mapFade") != nil)
        #expect(middle.animation(forKey: "mapFade") != nil)
    }

    @Test func resizeDuringRevealTransfersTheOutgoingImageAndItsClock() throws {
        _ = NSApplication.shared
        guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == false else { return }
        let source = MapTransition()
        let next = MapTransition()
        defer { source.clear(); next.clear() }
        let first = CALayer()
        first.bounds = CGRect(origin: .zero, size: size)
        let second = CALayer()
        second.bounds = CGRect(x: 0, y: 0, width: 300, height: 620)
        first.addSublayer(source.map.layer)
        second.addSublayer(next.map.layer)
        let destination = try artwork(0xF7F7F7)
        source.display(try artwork(0x080808))
        let outgoing = source.map.layer
        source.display(destination)
        let original = try #require(outgoing.animation(forKey: "mapFade"))
        next.display(destination)
        next.continueTransition(from: source)
        source.clear()
        #expect(outgoing.superlayer === second)
        #expect(outgoing.frame.contains(second.bounds.insetBy(dx: 0.01, dy: 0.01)))
        #expect(outgoing.animation(forKey: "mapFade")?.beginTime == original.beginTime)
        #expect(outgoing.animation(forKey: "mapFade")?.duration == original.duration)
        #expect(next.map.layer.contents as AnyObject === destination.background)
    }

    @Test(.timeLimit(.minutes(1)))
    func repeatedWaitResizeAndReversalReuseTheSameFrost() async throws {
        _ = NSApplication.shared
        let original = MapTransition()
        let replacement = MapTransition()
        defer { original.clear(); replacement.clear() }
        let image = try artwork(0x284F80)
        original.setDarkMode(true)
        original.display(image)
        original.wait(over: image)
        let glass = try await waitForFrost(on: original.map.layer)
        #expect(glass.sublayers?.first?.isHidden == false)
        original.wait(over: image)
        #expect(frost(on: original.map.layer) === glass)
        replacement.display(image)
        replacement.wait(over: image)
        replacement.continueTransition(from: original)
        let carried = try #require(frost(on: replacement.map.layer))
        #expect(carried.contents as AnyObject === glass.contents as AnyObject)
        #expect(carried.sublayers?.first?.isHidden == true)
        #expect(carried.opacity == 1)
        #expect(carried.animation(forKey: "mapFade")?.beginTime == glass.animation(forKey: "mapFade")?.beginTime)
        replacement.display(image)
        #expect(replacement.waiting == false)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == false {
            #expect(carried.opacity == 0)
            replacement.wait(over: image)
            #expect(frost(on: replacement.map.layer) === carried)
            #expect(carried.opacity == 1)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func returningToASpaceMidLoadRestoresTheImageAndOnlyTheLastRequestWins() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false, placeNames: false).save(to: defaults)
        let first = try artwork(0x18364E)
        let final = try artwork(0xBD8353)
        let requested = AsyncStream<GeoPoint>.makeStream()
        let middle = AsyncStream<Void>.makeStream()
        let last = AsyncStream<Void>.makeStream()
        defer { requested.continuation.finish(); middle.continuation.finish(); last.continuation.finish() }
        let paris = GeoPoint(latitude: 48, longitude: 2)
        let tokyo = GeoPoint(latitude: 35, longitude: 139)
        var attempts = 0
        let provider = AppleImagery { map, _, _ in
            attempts += 1
            requested.continuation.yield(map.center)
            if map.center == paris { for await _ in middle.stream {} }
            if map.center == tokyo {
                for await _ in last.stream {}
                return final.background
            }
            return first.background
        }
        let desktop = Desktop(frame: CGRect(origin: .zero, size: size), scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        func waitForMap() async {
            while model.loadingMap {
                await withCheckedContinuation { signal in
                    withObservationTracking { _ = model.loadingMap } onChange: { signal.resume() }
                }
            }
        }

        var loads = requested.stream.makeAsyncIterator()
        model.resetScreens()
        await waitForMap()
        #expect(await loads.next() == .seattle)
        let id = try #require(desktop.artwork?.id)
        let base = try #require(desktop.window.contentView?.layer?.sublayers?.first)
        model.choose(point: paris, name: "Paris")
        #expect(await loads.next() == paris)
        model.choose(point: tokyo, name: "Tokyo")
        #expect(await loads.next() == tokyo)
        middle.continuation.finish()
        desktop.window.orderOut(nil)
        for _ in 0..<4 { model.desktopDidReturn() }
        #expect(model.loadingMap && model.previewWaiting)
        #expect(model.previewMap?.id == id)
        #expect(desktop.window.isVisible && desktop.window.isOpaque)
        #expect(base.contents as AnyObject === first.background)
        #expect(desktop.snapshot == nil)
        #expect(desktop.hasHoverTargets == false)
        #expect(desktop.trackedIDs.isEmpty)
        #expect(model.followChoices.isEmpty)
        last.continuation.finish()
        await waitForMap()
        #expect(attempts == 3)
        #expect(desktop.artwork?.background === final.background)
        #expect(desktop.map?.center == tokyo)
        #expect(model.previewWaiting == false)
        #expect(model.previewMap?.id == desktop.artwork?.id)
    }
}
