import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct ChristmasAnimationTests {
    private func scene(_ kind: Marker.Kind, id: String, at time: CFTimeInterval, preview: Bool = false) throws
        -> (root: CALayer, traffic: TrafficLayer, marker: Marker) {
        let map = try #require(Projection(mercatorCenter: .seattle, size: CGSize(width: 800, height: 500), span: 300))
        let marker = try #require(Marker(id: id, label: "TEST", kind: kind, current: map.center,
                                         previous: map.center.moved(bearing: 270, kilometers: 5), map: map))
        let root = CALayer()
        root.bounds = map.bounds
        let traffic = TrafficLayer(parent: root, scale: preview ? 2 : 1, palette: .pacific,
                                   labelMode: preview ? .preview : .hover, style: .christmas)
        traffic.update([marker], labels: false, at: time)
        return (root, traffic, marker)
    }

    private func layer(_ name: String, in root: CALayer) -> CALayer? {
        if root.name == "SkyAbove." + name { return root }
        for child in root.sublayers ?? [] {
            if let result = layer(name, in: child) { return result }
        }
        return nil
    }

    @Test func eachFlightPulsesTheLightBehindItsStaticGlass() throws {
        let first = try scene(.aircraft, id: "12", at: 10)
        let second = try scene(.aircraft, id: "13", at: 10)
        let glow = try #require(layer("christmasGlow", in: first.root))
        let bulb = try #require(layer("christmasBulb", in: first.root))
        let siblings = try #require(bulb.superlayer?.sublayers)
        let glassIndex = try #require(siblings.firstIndex(of: bulb))
        let lightIndex = try #require(siblings.firstIndex(of: glow))
        #expect(lightIndex < glassIndex)
        #expect(bulb.opacity == 1)
        // A one-shot fade is allowed when a flight enters the display.
        var node: CALayer? = bulb
        while let current = node {
            let animations = (current.animationKeys() ?? []).compactMap { current.animation(forKey: $0) }
            #expect(animations.allSatisfy { $0.repeatCount <= 1 })
            node = current.superlayer
        }
        let fade = try #require(glow.animation(forKey: "twinkle") as? CAKeyframeAnimation)
        let other = try #require(layer("christmasGlow", in: second.root)?.animation(forKey: "twinkle"))
        #expect(fade.keyPath == "opacity")
        #expect(fade.repeatCount == .infinity)
        #expect(fade.duration != other.duration)
        #expect(fade.timeOffset / fade.duration != other.timeOffset / other.duration)
        let levels = try #require(fade.values as? [Double])
        let dim = try #require(levels.min())
        let bright = try #require(levels.max())
        #expect(bright - dim > 0.5)
        #expect(levels.first == levels.last)
        #expect(fade.timingFunctions?.count == levels.count - 1)

        let glass = try #require(bulb.contents as AnyObject?)
        let light = try #require(glow.contents as AnyObject?)
        #expect(glass !== light)
        first.traffic.update([first.marker], labels: false, fadeChanges: false, at: 12)
        #expect(glow.animation(forKey: "twinkle") == nil)
        #expect(glow.opacity > 0)
        #expect(glow.contents as AnyObject? === light)
        #expect(bulb.opacity == 1)
        #expect(bulb.contents as AnyObject? === glass)
    }

    @Test func lightShinesThroughTheGlassAndBeyondTheRim() throws {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let display = try scene(.aircraft, id: "12", at: 10)
        display.traffic.update([display.marker], labels: false, fadeChanges: false, at: 11)
        let glow = try #require(layer("christmasGlow", in: display.root))
        func sample() throws -> (core: UInt8, halo: UInt8) {
            let image = try #require(Canvas.image(size: CGSize(width: 48, height: 48), scale: 2) { context in
                context.translateBy(x: 24 - display.marker.point.x, y: 24 - display.marker.point.y)
                display.root.render(in: context)
            })
            let pixels = try #require(image.dataProvider?.data as Data?)
            let alpha = (image.height / 2) * image.bytesPerRow + (image.width / 2) * 4 + 3
            return (pixels[alpha], pixels[alpha + 28 * 4])
        }
        let lit = try sample()
        glow.isHidden = true
        let glass = try sample()
        #expect(glass.core > 0)
        #expect(lit.core > glass.core)
        #expect(glass.halo == 0)
        #expect(lit.halo > 0)
    }

    @Test func starsBoostTheirSteadySpinByOneOrTwoCompleteTurns() throws {
        let desktop = try scene(.satellite, id: "16", at: 11)
        let star = try #require(layer("christmasStar", in: desktop.root))
        let spin = try #require(star.animation(forKey: "spin") as? CAKeyframeAnimation)
        #expect(spin.keyPath == "transform.rotation.z")
        #expect(spin.repeatCount == .infinity)
        let other = try scene(.satellite, id: "17", at: 11)
        let neighbor = try #require(layer("christmasStar", in: other.root))
        let alternate = try #require(neighbor.animation(forKey: "spin") as? CAKeyframeAnimation)
        #expect(spin.keyTimes != alternate.keyTimes)
        let angles = try #require(spin.values as? [Double])
        let times = try #require(spin.keyTimes?.map { $0.doubleValue * spin.duration })
        let curves = try #require(spin.timingFunctions)
        try #require(curves.count == 12)
        try #require(angles.count == curves.count + 1)
        try #require(times.count == angles.count)
        let turns = angles.map { $0 / (2 * Double.pi) }
        let baseline = (turns[1] - turns[0]) / (times[1] - times[0])
        #expect((17.0...33.0).contains(1 / abs(baseline)))
        let total = turns[curves.count] - turns[0]
        #expect(abs(total - total.rounded()) < 0.001)
        for i in curves.indices {
            let duration = times[i + 1] - times[i]
            try #require(duration > 0)
            let speed = (turns[i + 1] - turns[i]) / duration
            #expect(speed * baseline > 0)
            var start = [Float](repeating: 0, count: 2)
            var end = [Float](repeating: 0, count: 2)
            curves[i].getControlPoint(at: 1, values: &start)
            curves[i].getControlPoint(at: 2, values: &end)
            if i.isMultiple(of: 2) {
                #expect(abs(speed - baseline) < 0.0001)
                #expect(start[0] == start[1] && end[0] == end[1])
                continue
            }
            #expect((1.3...3.0).contains(duration))
            let extra = abs((speed - baseline) * duration)
            #expect(abs(extra - 1) < 0.001 || abs(extra - 2) < 0.001)

            // The slopes of the first and last Bézier handles give the
            // instantaneous speed at each join with the slower rotation.
            let entry = speed * Double(start[1] / start[0])
            let exit = speed * Double((1 - end[1]) / (1 - end[0]))
            #expect(abs(entry - baseline) < 0.0001)
            #expect(abs(exit - baseline) < 0.0001)
        }
    }

    @Test func starsStayInPhaseAndRestUprightForReducedMotion() throws {
        let desktop = try scene(.satellite, id: "16", at: 11)
        let preview = try scene(.satellite, id: "16", at: 23, preview: true)
        let star = try #require(layer("christmasStar", in: desktop.root))
        let spin = try #require(star.animation(forKey: "spin") as? CAKeyframeAnimation)
        let copy = try #require(layer("christmasStar", in: preview.root)?.animation(forKey: "spin") as? CAKeyframeAnimation)
        #expect(copy.keyTimes == spin.keyTimes)
        #expect((copy.values as? [Double]) == (spin.values as? [Double]))
        #expect(copy.duration == spin.duration)
        let drift = (copy.timeOffset - copy.beginTime) - (spin.timeOffset - spin.beginTime)
        #expect(abs(drift.remainder(dividingBy: spin.duration)) < 0.001)

        desktop.traffic.update([desktop.marker], labels: false, fadeChanges: false, at: 24)
        #expect(star.animation(forKey: "spin") == nil)
        #expect(star.contents != nil)
        let tip = desktop.root.convert(CGPoint(x: star.bounds.midX, y: star.bounds.maxY), from: star)
        #expect(abs(tip.x - desktop.marker.point.x) < 0.001)
        #expect(tip.y > desktop.marker.point.y)
    }
}
