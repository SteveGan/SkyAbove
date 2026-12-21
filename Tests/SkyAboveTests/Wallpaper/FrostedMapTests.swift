import CoreGraphics
import Foundation
import Testing
@testable import SkyAbove

struct FrostedMapTests {
    @Test(arguments: [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920)])
    func softensWideBoundariesAndReducesContrastWithoutDarkEdges(size: CGSize) async throws {
        let image = try #require(Canvas.image(size: size, scale: 1) { context in
            context.setFillColor(0x424242.ink())
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(0xffffff.ink())
            context.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        })
        let frost = try #require(await FrostedMap.render(image))
        #expect(max(frost.width, frost.height) <= 448)
        #expect(frost.width * image.height == frost.height * image.width)
        #expect(frost.alphaInfo == .noneSkipLast)

        let pixels = try #require(frost.dataProvider?.data as Data?)
        func red(_ x: Int, _ y: Int) -> Int { Int(pixels[y * frost.bytesPerRow + x * 4]) }
        let x = frost.width / 2
        let y = frost.height / 2
        let dark = red(x / 2, y)
        let light = red(x + x / 2, y)
        #expect(red(0, 0) == dark)
        #expect(red(frost.width - 1, frost.height - 1) == light)
        #expect((92...97).contains(light - dark))
        #expect(abs(dark + light - (66 + 255)) <= 2)

        // A step edge should have completed about 16% of its rise one sigma
        // before its center, regardless of the screen's orientation.
        let sigma = max(frost.width, frost.height) / 25
        #expect((12...21).contains(red(x - sigma, y) - dark))
        #expect((12...21).contains(light - red(x + sigma, y)))
    }

    @Test(arguments: [CGSize(width: 1, height: 1), CGSize(width: 2, height: 448),
                      CGSize(width: 256, height: 112)], [0x0c0c0c, 0xeeeeee, 0x1163ed])
    func desaturatesWhilePreservingAverageBrightness(size: CGSize, color: Int) async throws {
        let image = try #require(Canvas.image(size: size, scale: 1, opaque: true) { context in
            context.setFillColor(color.ink())
            context.fill(CGRect(origin: .zero, size: size))
        })
        let frost = try #require(await FrostedMap.render(image))
        let source = try #require(image.dataProvider?.data as Data?)
        let result = try #require(frost.dataProvider?.data as Data?)
        func luma(_ data: Data) -> Double {
            0.2126 * Double(data[0]) + 0.7152 * Double(data[1]) + 0.0722 * Double(data[2])
        }
        #expect(abs(luma(result) - luma(source)) <= 1)
        let blueMinusRed = Int(result[2]) - Int(result[0])
        #expect(abs(2 * blueMinusRed - (Int(source[2]) - Int(source[0]))) <= 2)
    }

    @Test func cancelledRequestProducesNoOverlay() async throws {
        let image = try #require(Canvas.image(size: CGSize(width: 64, height: 64), scale: 1) { _ in })
        let result = await withTaskGroup(of: CGImage?.self) { group in
            group.cancelAll()
            group.addTask { await FrostedMap.render(image) }
            return await group.next() ?? nil
        }
        #expect(result == nil)
    }
}
