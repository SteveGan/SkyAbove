import Accelerate
import CoreGraphics

enum FrostedMap {
    /// Blur a small, opaque copy once. Core Animation can then fade it at display size.
    @concurrent
    static func render(_ image: CGImage) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let scale = min(1, 448 / CGFloat(max(image.width, image.height)))
        let size = CGSize(width: max(1, (CGFloat(image.width) * scale).rounded()),
                          height: max(1, (CGFloat(image.height) * scale).rounded()))
        let thumbnail = Canvas.image(size: size, scale: 1, opaque: true) { context in
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(origin: .zero, size: size))
        }
        guard !Task.isCancelled, let thumbnail,
              let (source, format) = try? vImage.PixelBuffer<vImage.Interleaved8x4>
                .makePixelBufferAndCGImageFormat(cgImage: thumbnail) else { return nil }

        // Match the glass to this map's average luma so a dark map stays dark.
        let (red, green, blue, _) = source.histogram()
        func mean(_ channel: [vImagePixelCount]) -> Double {
            let sum = channel.enumerated().reduce(0) { $0 + $1.offset * Int($1.element) }
            return Double(sum) / Double(thumbnail.width * thumbnail.height)
        }
        let luma = 0.2126 * mean(red) + 0.7152 * mean(green) + 0.0722 * mean(blue)

        // Three box passes approximate a Gaussian with sigma near 4% of the long edge.
        // Extend the edge pixels so the fade never reveals a dark seam between displays.
        let radius = max(thumbnail.width, thumbnail.height) / 25
        func diameter(_ length: Int) -> Int { 2 * min(radius, (length - 1) / 2) + 1 }
        let kernel = vImage.Size(width: diameter(thumbnail.width), height: diameter(thumbnail.height))
        let result = source.boxConvolved(kernelSize: kernel, edgeMode: .extend)
        result.boxConvolve(kernelSize: kernel, edgeMode: .extend, destination: source)
        source.boxConvolve(kernelSize: kernel, edgeMode: .extend, destination: result)
        guard !Task.isCancelled else { return nil }

        // Mix 50% neutral gray into each RGB channel to soften color and contrast.
        let gray = Int(luma.rounded())
        result.multiply(by: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 2],
                        divisor: 2, preBias: (0, 0, 0, 0),
                        postBias: (gray, gray, gray, 0), destination: source)
        return Task.isCancelled ? nil : source.makeCGImage(cgImageFormat: format)
    }
}
