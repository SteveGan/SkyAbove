import AppKit
import Testing
@testable import SkyAbove

struct DisplayLayoutTests {
    private typealias Display = DisplayLayout.Display
    private let primary = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    private let left = Display(id: 2, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), scale: 1)
    private let right = Display(id: 3, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080), scale: 1)

    @Test func repeatedNotificationsAndSecondaryReorderingKeepDesktops() {
        let layout = DisplayLayout([primary, left, right])
        #expect(layout == DisplayLayout([primary, left, right]))
        #expect(layout == DisplayLayout([primary, right, left]))
    }

    @Test func primaryAndConnectedDisplaysMatter() {
        let layout = DisplayLayout([primary, left])
        #expect(layout != DisplayLayout([left, primary]))
        #expect(layout != DisplayLayout([primary]))
        #expect(layout != DisplayLayout([primary, left, right]))
        let replacement = Display(id: 4, frame: left.frame, scale: left.scale)
        #expect(layout != DisplayLayout([primary, replacement]))
    }

    @Test func positionSizeAndBackingScaleMatter() {
        let layout = DisplayLayout([primary, left])
        let moved = Display(id: left.id, frame: left.frame.offsetBy(dx: 0, dy: 100), scale: left.scale)
        var frame = left.frame
        frame.size.height += 120
        let resized = Display(id: left.id, frame: frame, scale: left.scale)
        let retina = Display(id: left.id, frame: left.frame, scale: 2)
        #expect(layout != DisplayLayout([primary, moved]))
        #expect(layout != DisplayLayout([primary, resized]))
        #expect(layout != DisplayLayout([primary, retina]))
    }
}
