import Foundation
import Testing
@testable import SkyAbove

struct DisplayChoiceTests {
    private let primary = DisplayInfo(id: "main", name: "Monitor",
                                      frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), scale: 2)
    private let left = DisplayInfo(id: "left", name: "Monitor",
                                   frame: CGRect(x: -800, y: 0, width: 800, height: 1000), scale: 1)

    @Test func identicalNamesHaveDistinctNumbersAndKeepTheirSelectionIDs() {
        let choices = DisplayChoice.choices(for: [primary, left])
        #expect(choices.map(\.number) == [1, 2])
        #expect(choices.map(\.id) == ["main", "left"])
        #expect(choices.map(\.name) == ["Monitor", "Monitor"])
    }

    @Test func mixedDensityScreensUseLogicalSizesAndNegativeOffsets() {
        let size = CGSize(width: 120, height: 64)
        let thumbnails = DisplayChoice.choices(for: [primary, left]).map { $0.thumbnail(in: size) }
        #expect(thumbnails == [
            CGRect(x: 40, y: 7, width: 80, height: 50),
            CGRect(x: 0, y: 7, width: 40, height: 50)
        ])
    }

    @Test func spanDiagramUsesPhysicalSizes() {
        let screens = [primary, left]
        let layout = SpanLayout(displays: screens, anchor: primary.frame,
                                sizes: ["main": CGSize(width: 600, height: 375),
                                        "left": CGSize(width: 200, height: 250)])
        let choices = DisplayChoice.choices(for: screens, layout: layout)
        let thumbnails = choices.map { $0.thumbnail(in: CGSize(width: 120, height: 64)) }
        #expect(abs(thumbnails[0].width / thumbnails[1].width - 3) < 1e-9)
        #expect(abs(thumbnails[0].height / thumbnails[1].height - 1.5) < 1e-9)
        #expect(abs(thumbnails[0].minX - thumbnails[1].maxX) < 1e-9)
    }

    @Test func displayAboveTheMainScreenAppearsAtTheTopWithItsHorizontalOffset() {
        let top = DisplayInfo(id: "top", name: "Studio",
                              frame: CGRect(x: 400, y: 1000, width: 1200, height: 600), scale: 2)
        let size = CGSize(width: 164, height: 64)
        let thumbnails = DisplayChoice.choices(for: [primary, top]).map { $0.thumbnail(in: size) }
        #expect(thumbnails == [
            CGRect(x: 50, y: 24, width: 64, height: 40),
            CGRect(x: 66, y: 0, width: 48, height: 24)
        ])
    }

    @Test func emptyOrCollapsedLayoutProducesNoClickableArea() {
        #expect(DisplayChoice.choices(for: []).isEmpty)
        let choices = DisplayChoice.choices(for: [primary, left])
        #expect(choices.allSatisfy { $0.thumbnail(in: .zero).isEmpty })
    }
}
