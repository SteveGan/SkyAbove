import CoreGraphics
import CoreText

extension Sprite {
    static func hoverBackground(lightExplore: Bool) -> CGColor {
        lightExplore ? 0xffffff.ink(0.91) : 0x061221.ink(0.88)
    }

    static func hoverLabel(_ text: String, color: Int, scale: Double, lightExplore: Bool = false) -> CGImage? {
        // Bound work before shaping text from a feed, including long combining sequences.
        let source = String(decoding: text.utf8.prefix(512), as: UTF8.self)
        let rows = source.split(whereSeparator: \.isNewline).prefix(2)
        guard let title = rows.first else { return nil }
        let titleColor = lightExplore ? LightExploreInk.flightTitle : color
        var lines = [Canvas.text(String(title.prefix(48)), size: 12, color: titleColor.ink(), tracking: 0.25, mono: true)]
        if rows.count == 2, let details = rows.last {
            let neutral = lightExplore ? 0x253446 : 0xe7eef8
            lines.append(Canvas.text(String(details.prefix(48)), size: 12, color: neutral.ink(), tracking: 0.1))
        }

        let width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        let size = CGSize(width: ceil(width) + 18, height: lines.count == 2 ? 40 : 24)
        return Canvas.image(size: size, scale: scale) { ctx in
            let stroke = 1 / scale
            let box = CGRect(origin: .zero, size: size).insetBy(dx: stroke / 2, dy: stroke / 2)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 7, cornerHeight: 7, transform: nil))
            ctx.setFillColor(hoverBackground(lightExplore: lightExplore))
            ctx.setStrokeColor((lightExplore ? 0x142134 : 0xffffff).ink(0.17))
            ctx.setLineWidth(stroke)
            ctx.drawPath(using: .fillStroke)

            for (index, line) in lines.enumerated() {
                ctx.textPosition = CGPoint(x: 9, y: size.height - 16 * CGFloat(index + 1))
                CTLineDraw(line, ctx)
            }
        }
    }
}
