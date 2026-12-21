import CoreGraphics
import CoreText

enum Sprite {
    static let width = 36.0

    static func icon(_ icon: Marker.Icon, color: Int, scale: Double, lightExplore: Bool = false,
                     onBeacon: Bool = false) -> CGImage? {
        Canvas.image(size: CGSize(width: width, height: width), scale: scale) { ctx in
            let mid = width / 2
            ctx.translateBy(x: mid, y: mid)
            if onBeacon {
                // Keep the shadow inside the rim, including while the symbol turns.
                ctx.addEllipse(in: CGPoint.zero.box(SubscriptionBeacon.radius - MapPainter.markerRimWidth))
                ctx.clip()
                if icon == .iss { ctx.scaleBy(x: 0.865, y: 0.865) }
            }
            Canvas.glow(in: ctx, at: .zero, radius: mid, color: lightExplore ? 0xffffff : color, opacity: 0.27)
            silhouette(in: ctx, color: color, scale: scale, lightExplore: lightExplore,
                       isSatellite: icon.kind == .satellite) {
                drawBody(icon, in: ctx, mode: $0)
            }
            if icon == .satellite {
                let weight = lightExplore ? LightExploreInk.weight : 0
                ctx.setLineWidth(1.1 + 0.35 * weight)
                ctx.setStrokeColor(color.ink())
                let dish = CGMutablePath()
                dish.move(to: CGPoint(x: -3.6, y: 6.6))
                dish.addQuadCurve(to: CGPoint(x: 3.6, y: 6.6), control: CGPoint(x: 0, y: 3))
                ctx.addPath(dish)
                ctx.strokePath()
                if lightExplore {
                    ctx.setStrokeColor(LightExploreInk.edge.ink(weight))
                    ctx.addPath(dish)
                    ctx.strokePath()
                }
            }
            if icon == .starlink {
                drawStarlinkDetails(in: ctx, lightExplore: lightExplore)
            } else if icon.kind == .satellite {
                ctx.setFillColor((lightExplore ? color : 0xffffff).ink())
                ctx.fillEllipse(in: satelliteTip)
            }
        }
    }

    private static func silhouette(in ctx: CGContext, color: Int, scale: Double, lightExplore: Bool,
                                   isSatellite: Bool = false, draw: (CGPathDrawingMode) -> Void) {
        if lightExplore {
            // Stroke underneath the fill so thin wings, rotors and panels keep their full width.
            let weight = LightExploreInk.weight
            ctx.saveGState()
            ctx.setLineJoin(.round)
            ctx.setLineWidth(2 * (isSatellite ? 0.85 : 0.95) * weight)
            ctx.setStrokeColor(LightExploreInk.edge.ink(weight))
            ctx.setShadow(offset: .zero, blur: 3 * scale, color: 0xffffff.ink())
            draw(.stroke)
            ctx.restoreGState()
            ctx.setShadow(offset: .zero, blur: 1.65 * scale,
                          color: 0x204150.ink(0.48 * (1 - LightExploreInk.strength)))
        } else {
            ctx.setShadow(offset: .zero, blur: 3, color: 0x000617.ink())
        }
        ctx.setFillColor(color.ink())
        draw(.fill)
        if lightExplore { ctx.setShadow(offset: .zero, blur: 0, color: nil) }
    }

    private static let satelliteTip = CGRect(x: -1, y: 6.45, width: 2, height: 2)

    private static func drawBody(_ icon: Marker.Icon, in ctx: CGContext, mode: CGPathDrawingMode) {
        switch icon {
        case .airliner:
            ctx.move(to: CGPoint(x: 0, y: 11))
            ctx.addCurve(to: CGPoint(x: 1.46, y: 4), control1: CGPoint(x: 1.3, y: 10.6),
                         control2: CGPoint(x: 1.46, y: 8))
            let profile: [(Double, Double)] = [
                (1.46, 2.85), (9.7, -1.9), (9.7, -3.7), (1.35, -1.7),
                (0.92, -7.4), (3.65, -9.2), (3.65, -10.42), (0, -9.6)
            ]
            for (x, y) in profile { ctx.addLine(to: CGPoint(x: x, y: y)) }
            for (x, y) in profile.dropLast().reversed() { ctx.addLine(to: CGPoint(x: -x, y: y)) }
            ctx.addLine(to: CGPoint(x: -1.46, y: 4))
            ctx.addCurve(to: CGPoint(x: 0, y: 11), control1: CGPoint(x: -1.46, y: 8),
                         control2: CGPoint(x: -1.3, y: 10.6))
            ctx.drawPath(using: mode)
        case .lightPlane:
            // Short nose, straight tapered wings and a two-blade propeller.
            let profile: [(Double, Double)] = [
                (0.95, 6.5), (1.45, 3.5), (8.1, 3.25), (8.65, 2.8),
                (8.65, 1.25), (1.35, 0.45), (0.75, -5.15), (3.45, -5.8),
                (3.45, -7.2), (0.65, -7.05), (0, -8)
            ]
            ctx.move(to: CGPoint(x: 0, y: 8.1))
            for (x, y) in profile { ctx.addLine(to: CGPoint(x: x, y: y)) }
            for (x, y) in profile.dropLast().reversed() { ctx.addLine(to: CGPoint(x: -x, y: y)) }
            ctx.closePath()
            ctx.drawPath(using: mode)
            ctx.addPath(CGPath(roundedRect: CGRect(x: -3.6, y: 6.1, width: 7.2, height: 1.15),
                               cornerWidth: 0.55, cornerHeight: 0.55, transform: nil))
            ctx.drawPath(using: mode)
        case .helicopter:
            drawHelicopter(in: ctx, mode: mode)
        case .iss:
            drawISS(in: ctx, mode: mode)
        case .starlink:
            drawStarlink(in: ctx, mode: mode)
        case .satellite:
            ctx.addRect(CGRect(x: -8, y: -0.55, width: 16, height: 1.1))
            ctx.drawPath(using: mode)
            for x in [-9.0, 4.0] {
                let panel = CGRect(x: x, y: -2.65, width: 5, height: 5.3)
                if mode == .stroke { ctx.stroke(panel) } else { ctx.fill(panel) }
            }
            ctx.addPath(CGPath(roundedRect: CGRect(x: -2.2, y: -4, width: 4.4, height: 8),
                               cornerWidth: 0.9, cornerHeight: 0.9, transform: nil))
            ctx.drawPath(using: mode)
            if mode == .stroke { ctx.strokeEllipse(in: satelliteTip) }
        }
    }

    private static func drawISS(in ctx: CGContext, mode: CGPathDrawingMode) {
        // Four pairs of solar wings along a single truss.
        ctx.addRect(CGRect(x: -10, y: -0.6, width: 20, height: 1.2))
        for x in [-10.0, -5.5, 5.5, 10.0] {
            ctx.addRect(CGRect(x: x - 0.5, y: -1.5, width: 1, height: 3))
            for y in [-7.0, 1.5] {
                ctx.addRect(CGRect(x: x - 1.25, y: y, width: 2.5, height: 5.5))
            }
        }
        ctx.drawPath(using: mode)

        // A central spine with a wider aft module and transverse labs.
        ctx.addPath(CGPath(roundedRect: CGRect(x: -1.25, y: -6.5, width: 2.5, height: satelliteTip.maxY + 6.5),
                           cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
        ctx.addPath(CGPath(roundedRect: CGRect(x: -1.8, y: -4.75, width: 3.6, height: 3.5),
                           cornerWidth: 0.5, cornerHeight: 0.5, transform: nil))
        ctx.addPath(CGPath(roundedRect: CGRect(x: -3, y: 2.5, width: 6, height: 2.5),
                           cornerWidth: 0.6, cornerHeight: 0.6, transform: nil))
        ctx.drawPath(using: mode)
    }

    private static func drawStarlink(in ctx: CGContext, mode: CGPathDrawingMode) {
        func face(_ points: [(Double, Double)]) {
            ctx.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            ctx.closePath()
            ctx.drawPath(using: mode)
        }

        // Opposite solar wings and a shallow, oblique view of the flat body.
        ctx.saveGState()
        for _ in 0..<2 {
            face([(1, 0), (3, 1), (3, 1.9), (1, 0.9)])
            face([(2.7, -0.2), (8.4, 2.65), (8.4, 5.75), (2.7, 2.9)])
            ctx.rotate(by: .pi)
        }
        ctx.restoreGState()
        face([(-2.5, 0.3), (0.35, 1.8), (2.5, 0.2), (-0.35, -1.3)])
        face([(-2.5, -0.25), (-0.35, -1.85), (2.5, -0.35),
              (2.5, -1.05), (-0.35, -2.55), (-2.5, -0.95)])
    }

    private static func drawStarlinkDetails(in ctx: CGContext, lightExplore: Bool) {
        // Subdivide each wing without cutting gaps into its silhouette.
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(lightExplore ? LightExploreInk.edge.ink(0.32) : 0x081829.ink(0.45))
        ctx.setLineWidth(0.3)
        for x in [-6.5, -4.6, 4.6, 6.5] {
            ctx.move(to: CGPoint(x: x, y: x * 0.5 - 1.55))
            ctx.addLine(to: CGPoint(x: x, y: x * 0.5 + 1.55))
        }
        ctx.strokePath()
        if !lightExplore {
            ctx.setFillColor(0xffffff.ink())
            ctx.fillEllipse(in: CGPoint(x: 0, y: 0.25).box(0.75))
        }
    }

    private static func drawHelicopter(in ctx: CGContext, mode: CGPathDrawingMode) {
        // A rounded cabin tapers to a long boom. Only the fuselage carries the glow.
        ctx.move(to: CGPoint(x: 0, y: 8))
        ctx.addCurve(to: CGPoint(x: 1, y: -3), control1: CGPoint(x: 4.6, y: 8),
                     control2: CGPoint(x: 3.25, y: -1.4))
        ctx.addLine(to: CGPoint(x: 0.65, y: -10.5))
        ctx.addLine(to: CGPoint(x: -0.65, y: -10.5))
        ctx.addLine(to: CGPoint(x: -1, y: -3))
        ctx.addCurve(to: CGPoint(x: 0, y: 8), control1: CGPoint(x: -3.25, y: -1.4),
                     control2: CGPoint(x: -4.6, y: 8))
        ctx.drawPath(using: mode)
        ctx.addRect(CGRect(x: -2.8, y: -9.5, width: 5.6, height: 1.5))
        ctx.drawPath(using: mode)
    }

    static let rotorHub = CGPoint(x: width / 2, y: width / 2 + 1.5)

    static func helicopterRotor(color: Int, scale: Double, lightExplore: Bool) -> CGImage? {
        Canvas.image(size: CGSize(width: width, height: width), scale: scale) { ctx in
            ctx.translateBy(x: width / 2, y: width / 2)
            ctx.rotate(by: .pi / 4)
            silhouette(in: ctx, color: color, scale: scale, lightExplore: lightExplore) { mode in
                for _ in 0..<4 {
                    ctx.move(to: .zero)
                    ctx.addLine(to: CGPoint(x: -1.15, y: 10))
                    ctx.addLine(to: CGPoint(x: 0.75, y: 10))
                    ctx.addLine(to: CGPoint(x: 0.75, y: 0))
                    ctx.closePath()
                    ctx.rotate(by: .pi / 2)
                }
                ctx.drawPath(using: mode)
            }
            ctx.setFillColor(lightExplore ? LightExploreInk.edge.ink(LightExploreInk.weight) : 0x000617.ink(0.85))
            ctx.fillEllipse(in: CGPoint.zero.box(1.15))
        }
    }

    static func label(_ text: String, color: Int, scale: Double, lightExplore: Bool = false,
                      kind: Marker.Kind = .satellite, onBadge: Bool = false) -> CGImage? {
        let line = Canvas.text(String(text.prefix(48)), size: 10.5, color: color.ink(), tracking: 0.48, mono: true)
        let width = ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 12
        return Canvas.image(size: CGSize(width: width, height: 20), scale: scale) { ctx in
            if lightExplore && !onBadge {
                // Separate blue names from water and yellow call signs from pale land.
                let edge = kind == .satellite ? 0xffffff : LightExploreInk.edge
                ctx.setTextDrawingMode(.stroke)
                ctx.setLineJoin(.round)
                ctx.setLineWidth(2.35 * LightExploreInk.weight)
                ctx.setStrokeColor(edge.ink(LightExploreInk.weight))
                ctx.textPosition = CGPoint(x: 6, y: 6)
                CTLineDraw(line, ctx)
                ctx.setTextDrawingMode(.fill)
                let opacity = kind == .satellite ? 0.9 : 0.85 * (1 - LightExploreInk.strength)
                ctx.setShadow(offset: .zero, blur: 1.5 * scale, color: edge.ink(opacity))
            } else if !onBadge {
                ctx.setShadow(offset: .zero, blur: 4, color: 0x010513.ink())
            }
            ctx.textPosition = CGPoint(x: 6, y: 6)
            CTLineDraw(line, ctx)
        }
    }
}
