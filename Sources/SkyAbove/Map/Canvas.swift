import CoreGraphics
import CoreText
import Foundation

enum Canvas {
    static func image(size: CGSize, scale: CGFloat, opaque: Bool = false,
                      draw: (CGContext) throws -> Void) rethrows -> CGImage? {
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let context = CGContext(
            data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: alpha.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        try draw(context)
        return context.makeImage()
    }

    static func glow(in context: CGContext, at center: CGPoint, radius: Double, color: Int, opacity: Double) {
        guard let gradient = CGGradient(colorsSpace: nil, colors: [
            color.ink(opacity), color.ink(opacity * 0.38), color.ink(0)
        ] as CFArray, locations: [0, 0.4, 1]) else { return }
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: radius, options: [])
    }

    static func text(_ string: String, size: Double, color: CGColor, tracking: Double,
                     bold: Bool = false, mono: Bool = false) -> CTLine {
        let font = mono ? CTFontCreateWithName("Menlo-Bold" as CFString, size, nil)
            : CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTForegroundColorAttributeName as String): color,
            .init(kCTKernAttributeName as String): tracking,
            .init(kCTFontAttributeName as String): font as Any
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    }
}

extension CGPoint {
    func box(_ radius: Double) -> CGRect {
        CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
    }
}
