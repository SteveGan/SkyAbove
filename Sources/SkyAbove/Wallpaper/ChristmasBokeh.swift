import QuartzCore

/// A light has one fixed center for its whole life. The desktop and preview
/// can join the same sequence at any point, even with both feeds switched off.
@MainActor
final class ChristmasBokeh {
    let layer = CALayer()
    let animated: Bool
    private let seed: UInt32
    private let unit: CGFloat
    private let rate: Double
    private var nextBirth: Int?
    private var lights = [(layer: CALayer, end: CFTimeInterval)]()
    private var refill: Task<Void, Never>?

    private static let gold = texture(0xffc45a)
    private static let green = texture(0x8bb592)
    private static let ease = CAMediaTimingFunction(name: .easeInEaseOut)

    init(size: CGSize, seed: UInt32, animated: Bool) {
        self.seed = seed
        self.animated = animated
        unit = Evergreen.unit(for: size)
        rate = min(10, max(0.6, size.width * size.height / (185_000 * unit * unit)))
        layer.name = "SkyAbove.christmasBokeh"
        layer.frame = CGRect(origin: .zero, size: size)
    }

    deinit { refill?.cancel() }

    func start() {
        update(at: animated ? layer.convertTime(CACurrentMediaTime(), from: nil) : 0)
        guard animated else { return }
        // Schedule six seconds ahead. No per-frame callbacks, and no traffic
        // timer needed. The parent layer's clock pauses during Space gestures.
        refill = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5), tolerance: .milliseconds(250)) }
                catch { return }
                guard let self else { return }
                update(at: layer.convertTime(CACurrentMediaTime(), from: nil))
            }
        }
    }

    func update(at time: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        lights.removeAll { light in
            guard light.end <= time else { return false }
            light.layer.removeFromSuperlayer()
            return true
        }

        // Reconstruct only lights that could still be visible after a long gap.
        let oldest = Int(floor((time - 15) * rate))
        let first = max(oldest, nextBirth ?? oldest)
        let limit = Int(ceil((time + (animated ? 6 : 0)) * rate))
        guard first < limit else { return }
        nextBirth = limit
        for index in first..<limit {
            var random = ChristmasArtwork.Variation(state: seed ^ (UInt32(truncatingIfNeeded: index) &* 0x9e3779b9))
            let start = (Double(index) + random.next()) / rate
            let duration = 6 + 9 * random.next()
            guard start + duration > time else { continue }
            let light = CALayer()
            light.position = CGPoint(x: random.next() * layer.bounds.width, y: random.next() * layer.bounds.height)
            let diameter = (8 + 36 * random.next()) * unit * 4.8
            light.bounds.size = CGSize(width: diameter, height: diameter)
            light.contents = random.next() < 0.35 ? Self.gold : Self.green
            let strength = 0.06 + 0.10 * random.next()
            if animated {
                light.opacity = 0
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, strength, 0]
                fade.keyTimes = [0, NSNumber(value: 0.38 + 0.16 * random.next()), 1]
                fade.timingFunctions = [Self.ease, Self.ease]
                fade.duration = duration
                let grow = CABasicAnimation(keyPath: "transform.scale")
                grow.fromValue = 0.88
                grow.toValue = 1.06
                grow.duration = duration
                grow.timingFunction = Self.ease
                let bloom = CAAnimationGroup()
                bloom.animations = [fade, grow]
                bloom.beginTime = start
                bloom.duration = duration
                light.add(bloom, forKey: "bloom")
            } else {
                light.opacity = Float(strength * 0.55)
            }
            layer.addSublayer(light)
            lights.append((light, start + duration))
        }
    }

    // The original blurred rim, stored at full contrast so the two textures
    // can be reused at different brightnesses and sizes without banding.
    private static func texture(_ color: Int) -> CGImage? {
        let center = CGPoint(x: 96, y: 96)
        return Canvas.image(size: CGSize(width: 192, height: 192), scale: 1) { ctx in
            let colors = [0.92, 0.85, 1, 0.315, 0].map { color.ink($0) }
            if let glow = CGGradient(colorsSpace: nil, colors: colors as CFArray,
                                     locations: [0, 0.32, 0.39, 0.49, 1]) {
                ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: 96, options: [])
            }
        }
    }
}
