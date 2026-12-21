import AppKit
import Testing
@testable import SkyAbove

struct SpanningHoverTests {
    private let left = CGRect(x: 0, y: 0, width: 640, height: 480)
    private let right = CGRect(x: 640, y: 360, width: 400, height: 640)

    @MainActor
    @Test(arguments: [100.0, 430.0], [1.0, 2.0])
    func badgeAndHoverStayOnTheIconsScreenAtAGapOrSeam(y: Double, scale: Double) throws {
        let canvas = left.union(right)
        let map = try #require(Projection(mercatorCenter: .seattle, size: canvas.size, span: 640))
        let parent = CALayer()
        parent.frame = left
        let traffic = TrafficLayer(parent: parent, scale: scale, palette: .pacific, frame: canvas)
        traffic.displayBounds = [left, right]
        let coordinate = map.coordinate(at: CGPoint(x: 636, y: y))
        var marker = try #require(Marker(id: "1", label: "UAL123", kind: .aircraft,
                                        current: coordinate, previous: coordinate, map: map))
        marker.subscriptionLabel = "UA123"
        traffic.update([marker], labels: true, fadeChanges: false, at: 1)
        let root = try #require(parent.sublayers?.first)
        let group = try #require(root.sublayers?.first)
        let badge = try #require(group.sublayers?.first { $0.name == "SkyAbove.subscriptionCaption" })
        #expect(left.contains(root.convert(badge.bounds, from: badge)))

        traffic.updateHover(.zero, at: 1)
        traffic.updateHover(marker.point, at: 1.1)
        traffic.updateHover(marker.point, at: 1.5)
        let card = try #require(root.sublayers?.last?.sublayers?.last)
        #expect(badge.opacity == 0)
        #expect(card.isHidden == false)
        #expect(left.contains(root.convert(card.bounds, from: card)))
    }

    @Test func aLabelEnteringFromAGapStaysWithinTheDestinationScreenThroughItsMove() {
        let layout = HoverLayout(bounds: left.union(right), cities: [], targets: [], displayBounds: [left, right])
        let start = CGPoint(x: 650, y: 100)
        let end = CGPoint(x: 630, y: 100)
        let size = CGSize(width: 120, height: 40)
        let placement = layout.placement(for: size, at: start, movingTo: end)
        for point in [start, end] {
            let origin = CGPoint(x: point.x + placement.offset.x, y: point.y + placement.offset.y - size.height / 2)
            #expect(left.contains(CGRect(origin: origin, size: size)))
        }
    }

    @Test func sharedLayoutAvoidsTheAnchorDotAndLeavesTheCanvasCenterFree() {
        let anchor = CGRect(x: 0, y: 0, width: 1200, height: 600)
        let extensionScreen = CGRect(x: 1200, y: 0, width: 400, height: 600)
        let canvas = anchor.union(extensionScreen)
        let dot = CGPoint(x: anchor.midX, y: anchor.midY)
        let shared = HoverLayout(bounds: canvas, cities: [dot.box(18)], targets: [],
                                 displayBounds: [anchor, extensionScreen])
        let single = HoverLayout(bounds: canvas, cities: [], targets: [])
        let size = CGSize(width: 80, height: 20)
        let nearDot = CGPoint(x: dot.x - 45, y: dot.y)
        let nearMiddle = CGPoint(x: canvas.midX - 45, y: canvas.midY)
        #expect(shared.placement(for: size, at: nearDot, movingTo: nearDot).offset.x < 0)
        #expect(shared.placement(for: size, at: nearMiddle, movingTo: nearMiddle).offset.x > 0)
        #expect(single.placement(for: size, at: nearMiddle, movingTo: nearMiddle).offset.x < 0)
    }
}
