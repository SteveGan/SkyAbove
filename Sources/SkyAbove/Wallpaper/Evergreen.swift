import CoreGraphics
import Foundation

/// Small, reusable sprigs keep the cost of drawing individual needles
/// independent of the display size.
enum Evergreen {
    private static let foliage = (1...2).compactMap { sprig(seed: UInt32($0 * 71), scale: 1.5) }

    static func unit(for size: CGSize) -> CGFloat {
        min(1.25, max(0.52, min(size.width, size.height) / 940))
    }

    static func background(size: CGSize, scale: Double) -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let frame = CGRect(origin: .zero, size: size)
        let unit = unit(for: size)
        var random = ChristmasArtwork.Variation(state: 241225)
        // The far branches and pools of light are deliberately out of focus.
        // Reserve native resolution for the top layer of needles.
        let farScale = 0.5 / unit
        let distance = Canvas.image(size: size, scale: farScale, opaque: true) { ctx in
            // Canvas rounds up to whole pixels. Keep the period exact on both axes.
            ctx.scaleBy(x: CGFloat(ctx.width) / (size.width * farScale),
                        y: CGFloat(ctx.height) / (size.height * farScale))
            ctx.setFillColor(0x031612.ink())
            ctx.fill(frame)
            ctx.saveGState()
            ctx.scaleBy(x: size.width, y: size.height)
            let square = CGSize(width: 1, height: 1)
            wrapped(CGPoint(x: 0.31, y: 0.63), radius: 0.48, in: square) {
                Canvas.glow(in: ctx, at: $0, radius: 0.48, color: 0x12543e, opacity: 0.61)
            }
            wrapped(CGPoint(x: 0.77, y: 0.26), radius: 0.4, in: square) {
                Canvas.glow(in: ctx, at: $0, radius: 0.4, color: 0x12604c, opacity: 0.43)
            }
            ctx.restoreGState()
            branches(in: ctx, size: size, unit: unit, distant: true, random: &random)
        }
        guard let distance else { return nil }
        return Canvas.image(size: size, scale: scale, opaque: true) { ctx in
            ctx.scaleBy(x: CGFloat(ctx.width) / (size.width * scale),
                        y: CGFloat(ctx.height) / (size.height * scale))
            ctx.draw(distance, in: frame)
            branches(in: ctx, size: size, unit: unit, distant: false, random: &random)
        }
    }

    // Paint only the copies that cross an edge. Wrap each feature before
    // painting the next one so the stacking order also matches at the corners.
    private static func wrapped(_ center: CGPoint, radius: CGFloat, in size: CGSize, draw: (CGPoint) -> Void) {
        func copies(_ value: CGFloat, period: CGFloat) -> ClosedRange<Int> {
            Int(ceil((-radius - value) / period))...Int(floor(1 + (radius - value) / period))
        }
        for row in copies(center.y, period: size.height) {
            for column in copies(center.x, period: size.width) {
                draw(CGPoint(x: center.x + CGFloat(column) * size.width,
                             y: center.y + CGFloat(row) * size.height))
            }
        }
    }

    private static func branches(in ctx: CGContext, size: CGSize, unit: CGFloat, distant: Bool,
                                 random: inout ChristmasArtwork.Variation) {
        guard !foliage.isEmpty else { return }
        let count = Int(size.width * size.height / (62_000 * unit * unit))
        for index in 0..<count {
            let x = random.next() * size.width
            let y = random.next() * size.height
            let direction = x < size.width / 2 ? 1.0 : -1.0
            let angle = (random.next() - 0.5) * 2.15
            let length = unit * (0.95 + random.next() * 0.7)
            let box = CGRect(x: -208, y: -140, width: 416, height: 280)
            wrapped(CGPoint(x: x, y: y), radius: length * hypot(box.maxX, box.maxY), in: size) { point in
                ctx.saveGState()
                ctx.translateBy(x: point.x, y: point.y)
                ctx.rotate(by: angle)
                ctx.scaleBy(x: length * direction, y: length)
                ctx.setAlpha(distant ? 0.24 : 0.51)
                ctx.draw(foliage[index % foliage.count], in: box)
                ctx.restoreGState()
            }
        }
        // Preserve the foreground sprigs' seed now that the two distant
        // lights per branch (five random values each) are drawn separately.
        if distant {
            for _ in 0..<(count * 10) { _ = random.next() }
        }
    }

    private static func sprig(seed: UInt32, scale: CGFloat) -> CGImage? {
        let size = CGSize(width: 416, height: 280)
        return Canvas.image(size: size, scale: scale) { ctx in
            var random = ChristmasArtwork.Variation(state: seed)
            ctx.translateBy(x: 0, y: 118)
            ctx.setStrokeColor(0x091911.ink())
            ctx.setLineWidth(3)
            ctx.move(to: .zero)
            ctx.addQuadCurve(to: CGPoint(x: 346, y: 44), control: CGPoint(x: 173, y: 0))
            ctx.strokePath()
            for index in 0..<22 {
                let t = (CGFloat(index) + random.next() * 0.55) / 22
                let side = index.isMultiple(of: 2) ? -1.0 : 1.0
                let angle = t * 0.25 + side * ((1 - t) * 0.57 + random.next() * 0.36 + 0.18)
                ctx.saveGState()
                ctx.translateBy(x: 330 * t, y: 40 * t * t)
                ctx.rotate(by: angle)
                let length = (111 - 53 * t) * (0.72 + random.next() * 0.4)
                ctx.setLineWidth(1.25)
                ctx.move(to: .zero)
                ctx.addLine(to: CGPoint(x: length, y: 0))
                ctx.strokePath()
                // Dark needles underneath, glints of blue-green on the upper face.
                for (color, density, width) in [(0x010d0a, 64, 1.4), (0x094031, 32, 1.15),
                                               (0x22583c, 27, 0.75), (0x559169, 22, 0.47)] {
                    ctx.setFillColor(color.ink(0.86))
                    for i in 0..<density {
                        let u = random.next()
                        let x = length * u
                        let d = (12 + 16 * random.next()) * (1 - 0.27 * u)
                        let dy = (i.isMultiple(of: 2) ? 1.0 : -1.0) * d * (0.22 + 0.88 * random.next())
                        let w = width * (0.55 + random.next())
                        let bend = (random.next() - 0.6) * 5 + dy * 0.68
                        ctx.move(to: CGPoint(x: x, y: -w))
                        ctx.addQuadCurve(to: CGPoint(x: x + d, y: dy), control: CGPoint(x: x + d * 0.38, y: bend - w))
                        ctx.addQuadCurve(to: CGPoint(x: x, y: w), control: CGPoint(x: x + d * 0.38, y: bend + w))
                        ctx.closePath()
                    }
                    ctx.fillPath()
                }
                ctx.restoreGState()
            }
            // A sprig can start within the display. Fade its cut stem into the canopy.
            if let mask = CGGradient(colorsSpace: nil, colors: [0x000000.ink(0), 0x000000.ink()] as CFArray,
                                     locations: [0, 1]) {
                ctx.setBlendMode(.destinationIn)
                ctx.drawLinearGradient(mask, start: .zero, end: CGPoint(x: 150, y: 0), options: [.drawsAfterEndLocation])
            }
        }
    }
}
