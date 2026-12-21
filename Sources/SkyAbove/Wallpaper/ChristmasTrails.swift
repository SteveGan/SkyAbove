import QuartzCore

/// Stars shed flecks at points on their interpolated path. All flecks born
/// together share one camera transform, independent of their parent stars.
@MainActor
final class ChristmasTrails {
    private final class Batch {
        let layer = CALayer()
        let camera: ArtworkCamera?
        var sources = Set<String>()

        init(camera: ArtworkCamera?) {
            self.camera = camera
            layer.name = "SkyAbove.christmasDust"
        }

        // Follow can change both center and Mercator scale. Reproject a
        // whole batch with a single affine move, even in the cropped preview.
        func pan(with current: ArtworkCamera, at time: CFTimeInterval) {
            guard let camera else { return }
            func transform(to map: Projection) -> CATransform3D {
                let ratio = (camera.map.mercatorRect.width / map.mercatorRect.width)
                    * (map.size.width / camera.map.size.width)
                let center = map.project(camera.map.center)
                let offset = CGAffineTransform(translationX: center.x, y: center.y)
                    .scaledBy(x: ratio, y: ratio)
                    .translatedBy(x: -camera.map.origin.x, y: -camera.map.origin.y)
                return CATransform3DMakeAffineTransform(camera.transform.inverted()
                    .concatenating(offset).concatenating(current.transform))
            }
            let start = transform(to: current.map)
            let end = transform(to: current.next)
            layer.transform = end
            guard !CATransform3DEqualToTransform(start, end) else {
                layer.removeAnimation(forKey: "pan")
                return
            }
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: start)
            move.toValue = NSValue(caTransform3D: end)
            move.duration = Tracking.animationInterval
            move.beginTime = time
            move.timingFunction = CAMediaTimingFunction(name: .linear)
            layer.add(move, forKey: "pan")
        }
    }

    private let field = CALayer()
    private let rate: Double
    private let lifetime: Double
    private let detail: CGFloat
    private var batches = [Int: Batch]()
    private var camera: ArtworkCamera?
    private var animated = false
    private var now = 0.0
    private var cleanup: Task<Void, Never>?

    init(parent: CALayer, span: Double, preview: Bool) {
        // Shorter projected passes at wide ranges need fewer clusters.
        // Keep the same emission grid on all displays in a span.
        rate = min(4, max(1, ceil(720 / span)))
        lifetime = min(5.9, max(3.4, span / 88))
        detail = preview ? 0.66 : 1
        field.name = "SkyAbove.christmasTrails"
        field.zPosition = -1
        parent.addSublayer(field)
    }

    private func clear() {
        field.sublayers = nil
        batches.removeAll(keepingCapacity: true)
    }

    func begin(at time: CFTimeInterval, camera: ArtworkCamera?, animated: Bool, reset: Bool, active: Set<String>) {
        let restart = reset || !animated || !self.animated || now > time || (camera == nil) != (self.camera == nil)
        // A still uses a fixed phase, even if the same report is redrawn.
        now = animated ? time : 0
        self.camera = camera
        self.animated = animated
        if restart || !active.isEmpty {
            cleanup?.cancel()
            cleanup = nil
        }
        if restart {
            clear()
            return
        }
        for (tick, batch) in batches {
            let birth = Double(tick) / rate
            // Keep landed dust even if a star leaves. An early report can
            // change the next leg, so resample any future deposits.
            if birth + lifetime <= time || birth > time {
                batch.layer.removeFromSuperlayer()
                batches.removeValue(forKey: tick)
            }
        }
        if active.isEmpty, !batches.isEmpty, cleanup == nil {
            cleanup = Task { [weak self, lifetime] in
                do { try await Task.sleep(for: .seconds(lifetime)) } catch { return }
                self?.clear()
                self?.cleanup = nil
            }
        }
    }

    func emit(_ marker: Marker, motion: TrafficLabels.Motion) {
        let velocity = marker.groundVelocity
        let speed = hypot(velocity.dx, velocity.dy)
        guard speed > 0.01 else { return }
        let seed = ChristmasArtwork.seed(marker.id)
        let diameter = min(38 * detail, max(16 * detail, speed / rate * 1.85))
        let first = Int(floor((now - lifetime) * rate)) + 1
        // The particle born at the exact time of a still is invisible.
        let last = animated ? Int(floor((now + Tracking.animationInterval) * rate)) : -1
        for tick in first...last {
            let batch: Batch
            if let existing = batches[tick] {
                batch = existing
            } else {
                batch = Batch(camera: camera)
                batches[tick] = batch
                field.addSublayer(batch.layer)
            }
            guard batch.sources.insert(marker.id).inserted else { continue }
            // Only a fresh view or a still needs the initial tangent. From
            // then on a turn never moves the particles on the previous leg.
            let time = Double(tick) / rate
            let elapsed = time - now
            var point = elapsed < 0
                ? CGPoint(x: marker.point.x + velocity.dx * elapsed, y: marker.point.y + velocity.dy * elapsed)
                : motion.point(after: elapsed)
            if animated, let camera, let reference = batch.camera {
                let place = camera.coordinate(at: point, after: max(0, elapsed))
                point = reference.map.project(place).applying(reference.transform)
            }
            var random = ChristmasArtwork.Variation(state: seed &+ UInt32(truncatingIfNeeded: tick) &* 0x9e3779b9)
            let particle = CALayer()
            particle.name = "SkyAbove.christmasSpark"
            particle.contents = Self.dust[Int((random.next() * CGFloat(Self.dust.count - 1)).rounded())]
            particle.position = point
            particle.bounds = .init(x: 0, y: 0, width: diameter, height: diameter)
            // A slightly off-center bloom drifts as it expands.
            particle.anchorPoint = CGPoint(x: 0.38 + 0.24 * random.next(), y: 0.44 + 0.12 * random.next())
            particle.opacity = 0
            let drift = (random.next() - 0.5) * 1.4
            particle.setAffineTransform(CGAffineTransform(rotationAngle: marker.rotation + drift))
            let strength = 0.62 + 0.38 * random.next()
            let glow = ArtworkAnimation(start: time, duration: lifetime, stillTime: animated ? nil : now)
            glow.apply(particle, "opacity", values: [0, strength, 0.48 * strength, 0.82 * strength, 0],
                       times: [0, 0.035, 0.24, 0.29 + random.next() * 0.3, 1])
            glow.apply(particle, "transform.scale", values: [0.41, 0.83, 1.14 + random.next() * 0.55],
                       times: [0, 0.22, 1])
            batch.layer.addSublayer(particle)
        }
    }

    func finish() {
        guard let camera, animated else { return }
        for batch in batches.values { batch.pan(with: camera, at: now) }
    }

    /// Small reusable groups of flecks keep the layer count independent of
    /// the number of grains. Each group blooms and fades on its own clock.
    private static let dust = (0..<16).map { index in
        Canvas.image(size: CGSize(width: 28, height: 28), scale: 2) { ctx in
            var random = ChristmasArtwork.Variation(state: UInt32(index + 1) * 913)
            ctx.translateBy(x: 14, y: 14)
            Canvas.glow(in: ctx, at: .zero, radius: 10, color: 0xffa327, opacity: 0.27)
            for _ in 0..<14 {
                let x = (random.next() - random.next()) * 12
                let y = (random.next() - random.next()) * 12
                let radius = 0.32 + random.next() * 0.84
                ctx.setFillColor((random.next() < 0.65 ? 0xffc144 : 0xfff7ce).ink())
                ctx.fillEllipse(in: CGPoint(x: x, y: y).box(radius))
            }
            ctx.translateBy(x: random.next() * 7 - 3.5, y: random.next() * 7 - 3.5)
            Canvas.glow(in: ctx, at: .zero, radius: 7, color: 0xffb22d, opacity: 0.8)
            ChristmasArtwork.glint(in: ctx, radius: 3 + 3 * random.next(), opacity: 1)
        }
    }
}
