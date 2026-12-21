import QuartzCore
import Testing
@testable import SkyAbove

@MainActor
struct ChristmasBokehTests {
    private let size = CGSize(width: 1500, height: 940)

    @Test func eachBloomGrowsAndFadesInPlaceWithItsOwnTiming() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let field = ChristmasBokeh(size: size, seed: 1234, animated: true)
        field.update(at: 100)
        let lights = try #require(field.layer.sublayers)
        var textures = Set<ObjectIdentifier>()
        var durations = Set<Double>()
        var peaks = Set<Double>()
        for light in lights {
            #expect(field.layer.bounds.contains(light.position))
            #expect(light.opacity == 0)
            let image = try #require(light.contents as AnyObject?)
            textures.insert(ObjectIdentifier(image))
            let bloom = try #require(light.animation(forKey: "bloom") as? CAAnimationGroup)
            #expect((6...15).contains(bloom.duration))
            #expect(bloom.beginTime + bloom.duration > 100)
            durations.insert(bloom.duration)
            let changes = try #require(bloom.animations)
            #expect(changes.count == 2)
            let fade = try #require(changes.first as? CAKeyframeAnimation)
            let grow = try #require(changes.last as? CABasicAnimation)
            #expect(fade.keyPath == "opacity")
            let levels = try #require(fade.values as? [NSNumber]).map(\.doubleValue)
            #expect(levels.first == 0 && levels.last == 0)
            let peak = try #require(levels.max())
            #expect(peak > 0)
            peaks.insert(peak)
            #expect(grow.keyPath == "transform.scale")
            let start = try #require(grow.fromValue as? Double)
            let end = try #require(grow.toValue as? Double)
            #expect(start < 1 && end > 1)
        }
        #expect(textures.count == 2)
        #expect(durations.count > 10)
        #expect(peaks.count > 10)
    }

    @Test func latePreviewReconstructsVisibleLightsAndLongGapsRetireOldOnes() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let desktop = ChristmasBokeh(size: size, seed: 42, animated: true)
        let preview = ChristmasBokeh(size: size, seed: 42, animated: true)
        desktop.update(at: 100)
        let initial = try #require(desktop.layer.sublayers)
        desktop.update(at: 105)
        preview.update(at: 105)
        let current = try #require(desktop.layer.sublayers)
        let copy = try #require(preview.layer.sublayers)
        #expect(current.map(\.position) == copy.map(\.position))
        #expect(current.map(\.bounds) == copy.map(\.bounds))
        #expect(current.contains { initial.contains($0) })
        #expect(current.contains { !initial.contains($0) })
        for (light, mirror) in zip(current, copy) {
            #expect(light.animation(forKey: "bloom")?.beginTime == mirror.animation(forKey: "bloom")?.beginTime)
        }

        desktop.update(at: 86_400)
        let later = try #require(desktop.layer.sublayers)
        #expect(current.allSatisfy { $0.superlayer == nil })
        #expect(later.isEmpty == false)
        #expect(later.count <= 210) // At most 10 births/s over a 15 s lifetime and 6 s lookahead.
        #expect(later.allSatisfy { light in current.contains { $0.position == light.position } == false })
    }

    @Test func staticExportIsRepeatableAndReplacingArtworkReleasesTheField() throws {
        let image = try #require(Canvas.image(size: size, scale: 1) { _ in })
        let layers = MapLayers()
        layers.setMap(MapArtwork(size: size, background: image, annotations: [], style: .christmas, lightExplore: false))
        layers.setBokeh(animated: false)
        let field = try #require(layers.layer.sublayers?.first)
        let lights = try #require(field.sublayers)
        #expect(lights.allSatisfy { $0.opacity > 0 && $0.animationKeys()?.isEmpty != false })
        layers.removeBokeh()
        layers.setBokeh(animated: false)
        #expect(layers.layer.sublayers?.first?.sublayers?.map(\.position) == lights.map(\.position))
        layers.setBokeh(animated: true)
        let animated = try #require(layers.layer.sublayers?.first)
        layers.setMap(MapArtwork(size: size, background: image, annotations: [], style: .satellite, lightExplore: false))
        layers.setBokeh(animated: true)
        #expect(animated.superlayer == nil)
        #expect(layers.layer.sublayers?.contains { $0.name == "SkyAbove.christmasBokeh" } == false)
    }
}
