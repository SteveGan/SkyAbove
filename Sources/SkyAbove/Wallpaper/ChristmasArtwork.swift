import QuartzCore
import Foundation

/// Shared glass and gold textures. A single animation per marker runs
/// independently of the traffic sampler and never redraws the artwork.
struct ChristmasArtwork {
    private static let lights = [
        (0xff251b, 0xff5950, 0x980319),
        (0xff991a, 0xffce4c, 0xb64a04),
        (0xffdf9e, 0xfff8d8, 0xd09957)
    ].map { halo, glass, edge in
        (bulb: bulb(glass: glass, edge: edge, halo: halo), glow: glow(color: halo))
    }
    private static let star = starImage()
    private static let starName = "SkyAbove.christmasStar"
    @MainActor private static let ease = CAMediaTimingFunction(name: .easeInEaseOut)

    private let detail: CGFloat
    private let reach: CGFloat

    init(preview: Bool, span: Double) {
        detail = preview ? 0.56 : 1
        reach = min(1, max(0.42, 330 / span))
    }

    static func background(size: CGSize, scale: Double) -> CGImage? {
        // Prepare the shared textures off the main actor with the background.
        _ = lights
        _ = star
        return Evergreen.background(size: size, scale: scale)
    }

    @MainActor
    static func watchRing() -> CALayer {
        let ring = CALayer()
        ring.name = "SkyAbove.watchRing"
        ring.bounds.size = CGSize(width: 22, height: 22)
        ring.cornerRadius = 11
        ring.borderWidth = 1
        ring.borderColor = 0xffda8b.ink(0.92)
        return ring
    }

    @MainActor
    func install(_ marker: Marker, icon: CALayer) -> CALayer {
        switch marker.kind {
        case .aircraft:
            // Keep each bulb's color, size and tilt stable across displays.
            let key = marker.id.utf8.reduce(0) { ($0 * 131 + Int($1)) % 65521 }
            let variation = CGFloat(key % 101) / 100
            let light = Self.lights[key % Self.lights.count]
            icon.name = "SkyAbove.christmasBulb"
            icon.contents = light.bulb
            let size = (0.86 + 0.22 * variation) * sqrt(detail)
            icon.bounds.size = CGSize(width: 32 * size, height: 32 * size)
            icon.setAffineTransform(CGAffineTransform(rotationAngle: (variation - 0.5) * 0.9))
            // The filament and its halo shine through the glass. Keep the
            // socket, rim and reflections in front of the animated light.
            let glow = CALayer()
            glow.name = "SkyAbove.christmasGlow"
            glow.contents = light.glow
            glow.bounds = CGPoint.zero.box(44 * size * sqrt(reach))
            glow.setAffineTransform(icon.affineTransform())
            icon.superlayer?.insertSublayer(glow, below: icon)
            return glow
        case .satellite:
            icon.name = Self.starName
            icon.contents = Self.star
            let diameter = 48 * sqrt(detail)
            icon.bounds.size = CGSize(width: diameter, height: diameter)
            return icon
        }
    }

    @MainActor
    static func setMotion(_ enabled: Bool, on layer: CALayer, id: String, at time: CFTimeInterval) {
        let star = layer.name == starName
        let key = star ? "spin" : "twinkle"
        layer.removeAnimation(forKey: key)
        guard enabled else { return }
        // A late preview or another display joins the same cycle. Keep all
        // 32 bits of the ID hash so dense groups can have distinct rhythms.
        var random = Variation(state: seed(id))
        let cycle = star ? spin(&random) : twinkle(&random)
        let phase = Double(random.next()) * cycle.duration
        cycle.repeatCount = .infinity
        cycle.beginTime = time
        cycle.timeOffset = (time + phase).truncatingRemainder(dividingBy: cycle.duration)
        layer.add(cycle, forKey: key)
    }

    static func seed(_ id: String) -> UInt32 {
        id.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
    }

    @MainActor
    private static func twinkle(_ random: inout Variation) -> CAKeyframeAnimation {
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0.08, 1.0, 0.08]
        light.keyTimes = [0, NSNumber(value: 0.4 + 0.2 * Double(random.next())), 1]
        light.timingFunctions = [ease, ease]
        light.duration = 3 + 4 * Double(random.next())
        return light
    }

    /// A constant spin plus occasional extra revolutions. Choose a whole
    /// number of background turns so the loop meets at the same angle.
    @MainActor
    private static func spin(_ random: inout Variation) -> CAKeyframeAnimation {
        let turn = (random.next() < 0.5 ? -2.0 : 2.0) * Double.pi
        var times = [0.0]
        var extras = [0.0]
        var duration = 0.0
        for _ in 0..<6 {
            duration += 9 + 15 * random.next()
            times.append(duration)
            extras.append(0)
            let turns = random.next() < 0.5 ? 1.0 : 2.0
            duration += 0.55 + 0.9 * turns + 0.5 * random.next()
            times.append(duration)
            extras.append(turns)
        }
        let speed = (duration / (21 + 5 * random.next())).rounded() / duration
        var angles = [0.0]
        var timing = [CAMediaTimingFunction]()
        let linear = CAMediaTimingFunction(name: .linear)
        for i in times.indices.dropFirst() {
            let base = speed * (times[i] - times[i - 1])
            let travel = base + extras[i]
            angles.append(angles[i - 1] + turn * travel)
            // The slope at each end must equal the ordinary spin rate.
            // Only the extra turns ease in and out during a burst.
            let tangent = Float(base / travel) / 3
            timing.append(extras[i] == 0 ? linear : CAMediaTimingFunction(
                controlPoints: 1 / 3, tangent, 2 / 3, 1 - tangent))
        }
        let spin = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        spin.duration = duration
        spin.values = angles
        spin.keyTimes = times.map { NSNumber(value: $0 / duration) }
        spin.timingFunctions = timing
        return spin
    }

    private static func bulb(glass: Int, edge: Int, halo: Int) -> CGImage? {
        Canvas.image(size: CGSize(width: 32, height: 32), scale: 3) { ctx in
            ctx.translateBy(x: 16, y: 16)
            // Ribbed brass socket, just above the glass shoulder.
            ctx.setFillColor(0x423724.ink())
            ctx.fill(CGRect(x: -2.7, y: 4, width: 5.4, height: 5.4))
            for y in [5.5, 7.0, 8.5] {
                ctx.setFillColor(0xc19554.ink())
                ctx.fill(CGRect(x: -2.9, y: y, width: 5.8, height: 0.8))
                ctx.setFillColor(0xffe3a8.ink())
                ctx.fill(CGRect(x: -1.9, y: y, width: 1.4, height: 0.8))
            }
            let glassPath = CGMutablePath()
            glassPath.move(to: CGPoint(x: -2.5, y: 5.5))
            glassPath.addCurve(to: CGPoint(x: 0, y: -7.8), control1: CGPoint(x: -7.3, y: 3.6),
                               control2: CGPoint(x: -4.2, y: -5.8))
            glassPath.addCurve(to: CGPoint(x: 2.5, y: 5.5), control1: CGPoint(x: 4.2, y: -5.8),
                               control2: CGPoint(x: 7.3, y: 3.6))
            glassPath.closeSubpath()
            ctx.saveGState()
            ctx.addPath(glassPath)
            ctx.clip()
            guard let pigment = CGGradient(colorsSpace: nil, colors: [
                glass.ink(0.10), halo.ink(0.30), edge.ink(0.72), edge.ink(), glass.ink()
            ] as CFArray, locations: [0, 0.34, 0.68, 0.84, 1]) else { return }
            ctx.scaleBy(x: 1, y: 1.42)
            ctx.drawRadialGradient(pigment, startCenter: CGPoint(x: -0.55, y: 0), startRadius: 0,
                                   endCenter: .zero, endRadius: 5.1, options: [.drawsAfterEndLocation])
            ctx.setFillColor(0xfffcf2.ink())
            ctx.fillEllipse(in: CGRect(x: -3.33, y: 0.35, width: 1.36, height: 2.17))
            ctx.fillEllipse(in: CGPoint(x: -2.5, y: -0.6).box(0.43))
            ctx.restoreGState()
            ctx.addPath(glassPath)
            ctx.setStrokeColor(glass.ink())
            ctx.setLineWidth(0.55)
            ctx.strokePath()
        }
    }

    private static func glow(color: Int) -> CGImage? {
        Canvas.image(size: CGSize(width: 88, height: 88), scale: 3) { ctx in
            ctx.translateBy(x: 44, y: 44)
            Canvas.glow(in: ctx, at: .zero, radius: 44, color: color, opacity: 0.48)
            Canvas.glow(in: ctx, at: .zero, radius: 20, color: color, opacity: 0.73)
            Canvas.glow(in: ctx, at: .zero, radius: 13, color: color, opacity: 0.84)
            glint(in: ctx, radius: 19, opacity: 0.36)
            ctx.scaleBy(x: 1, y: 1.45)
            Canvas.glow(in: ctx, at: .zero, radius: 4.5, color: 0xffe097, opacity: 1)
            ctx.setFillColor(0xfffee9.ink())
            ctx.fillEllipse(in: CGPoint.zero.box(1.65))
        }
    }

    private static func starImage() -> CGImage? {
        Canvas.image(size: CGSize(width: 48, height: 48), scale: 3) { ctx in
            ctx.translateBy(x: 24, y: 24)
            Canvas.glow(in: ctx, at: .zero, radius: 24, color: 0xff9e25, opacity: 0.52)
            Canvas.glow(in: ctx, at: .zero, radius: 12, color: 0xffbf35, opacity: 0.9)
            // Fold each of the five points along its center to catch the light.
            let facets = [0xffffdb, 0xffb82c, 0xffeb94, 0xd7810d, 0xffc946,
                          0xffe889, 0xe79b17, 0xffd357, 0xfff7bb, 0xffce52]
            for (index, color) in facets.enumerated() {
                ctx.move(to: .zero)
                ctx.addLine(to: CGPoint(x: 0, y: 9.6))
                ctx.addLine(to: CGPoint(x: index.isMultiple(of: 2) ? -2.55 : 2.55, y: 3.5))
                ctx.closePath()
                ctx.setFillColor(color.ink())
                ctx.setStrokeColor(color.ink())
                ctx.setLineWidth(0.29)
                ctx.drawPath(using: .fillStroke)
                if !index.isMultiple(of: 2) { ctx.rotate(by: 2 * .pi / 5) }
            }
            Canvas.glow(in: ctx, at: .zero, radius: 5.5, color: 0xfffee6, opacity: 0.9)
            ctx.translateBy(x: -0.6, y: 3)
            glint(in: ctx, radius: 5, opacity: 1)
        }
    }

    static func glint(in ctx: CGContext, radius: CGFloat, opacity: CGFloat) {
        ctx.setFillColor(0xfffee2.ink(opacity))
        for _ in 0..<4 {
            ctx.move(to: CGPoint(x: radius, y: 0))
            ctx.addCurve(to: CGPoint(x: 0, y: radius), control1: .zero, control2: .zero)
            ctx.addLine(to: .zero)
            ctx.fillPath()
            ctx.rotate(by: .pi / 2)
        }
    }

    /// Keep foliage and animation timing stable across displays.
    struct Variation {
        var state: UInt32

        mutating func next() -> CGFloat {
            state = state &* 1664525 &+ 1013904223
            return CGFloat(state) / CGFloat(UInt32.max)
        }
    }
}
