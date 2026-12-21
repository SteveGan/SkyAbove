import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct HoverDelayTests {
    private let parent = CALayer()
    private let traffic: TrafficLayer
    private let primary: Marker
    private let alternate: Marker
    private let start = CACurrentMediaTime()

    init() throws {
        let map = try #require(Projection(mercatorCenter: .seattle, size: CGSize(width: 1100, height: 600), span: 640))
        parent.bounds = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        func sample(_ id: String, _ kind: Marker.Kind, x: Double) throws -> Marker {
            let point = map.coordinate(at: CGPoint(x: x, y: 300))
            return try #require(Marker(id: id, label: id, kind: kind, current: point, previous: point, map: map))
        }
        primary = try sample("UAL123", .aircraft, x: 200)
        alternate = try sample("ISS", .satellite, x: 700)
        traffic.update([primary, alternate], labels: true, at: start)
        traffic.updateHover(.zero, at: start)
    }

    private func reveal(_ marker: Marker) throws -> CALayer {
        let group = try #require(parent.sublayers?.first?.sublayers?.first { $0.position == marker.point })
        let label = try #require(group.sublayers?.last)
        traffic.updateHover(marker.point, at: start + 1)
        traffic.updateHover(marker.point, at: start + 1.31)
        try #require(label.isHidden == false)
        return label
    }

    private func fade(_ label: CALayer) throws -> CABasicAnimation {
        try #require(label.animation(forKey: "opacity") as? CABasicAnimation)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func onlySatelliteLabelsStayVisibleForOneSecondBeforeFading(kind: Marker.Kind) throws {
        // Keep animations on detached layers until the test has inspected them.
        CATransaction.begin()
        defer { CATransaction.commit() }
        let label = try reveal(kind == .aircraft ? primary : alternate)
        let enter = try fade(label)
        #expect(enter.fromValue as? Float == 0)
        #expect(enter.toValue as? Float == 1)
        #expect(enter.duration == 0.2)
        let exit = start + 2
        let wake = traffic.updateHover(.zero, at: exit)
        let fadeAt = kind == .satellite ? exit + 1 : exit
        if kind == .satellite {
            #expect(wake == 1)
            traffic.updateHover(.zero, at: fadeAt - 0.001)
            #expect(label.opacity == 1)
            traffic.updateHover(.zero, at: fadeAt)
        }
        let leave = try fade(label)
        #expect(leave.fromValue as? Float == 1)
        #expect(leave.toValue as? Float == 0)
        #expect(leave.duration == 0.2)
        #expect(abs(leave.beginTime - fadeAt) < 0.00001)
        traffic.updateHover(.zero, at: fadeAt + 0.21)
        #expect(label.isHidden)
    }

    @Test func returningDuringGraceCancelsTheDeadlineWithoutRestartingTheFade() throws {
        let label = try reveal(alternate)
        traffic.updateHover(.zero, at: start + 2)
        traffic.updateHover(alternate.point, at: start + 2.9)
        traffic.updateHover(alternate.point, at: start + 3.3)
        #expect(label.opacity == 1)
        #expect(label.isHidden == false)
        #expect(label.animation(forKey: "opacity")?.beginTime != start + 2.9)
        traffic.updateHover(.zero, at: start + 4)
        traffic.updateHover(.zero, at: start + 4.99)
        #expect(label.opacity == 1)
        traffic.updateHover(.zero, at: start + 5)
        #expect(label.opacity == 0)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func returningMidFadeReversesFromTheCurrentOpacityEvenAcrossReports(kind: Marker.Kind) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let marker = kind == .aircraft ? primary : alternate
        let label = try reveal(marker)
        traffic.updateHover(.zero, at: start + 2)
        let fadeAt = kind == .satellite ? start + 3 : start + 2
        if kind == .satellite { traffic.updateHover(.zero, at: fadeAt) }
        traffic.update([primary, alternate], labels: true, at: fadeAt + 0.08)
        traffic.updateHover(marker.point, at: fadeAt + 0.10)
        let reentry = try fade(label)
        let from = try #require(reentry.fromValue as? Float)
        #expect(abs(from - 0.5) < 0.0001)
        #expect(reentry.toValue as? Float == 1)
        #expect(label.isHidden == false)
        traffic.updateHover(marker.point, at: fadeAt + 0.4)
        #expect(label.opacity == 1)
    }

    @Test func passOverAnotherTargetDoesNotExtendTheOriginalDeadline() throws {
        let label = try reveal(alternate)
        traffic.updateHover(.zero, at: start + 2)
        traffic.updateHover(primary.point, at: start + 2.1) { false }
        #expect(label.isHidden == false)
        traffic.updateHover(.zero, at: start + 2.5)
        traffic.updateHover(primary.point, at: start + 2.8)
        traffic.updateHover(.zero, at: start + 2.99)
        #expect(label.opacity == 1)
        traffic.updateHover(.zero, at: start + 3)
        #expect(label.opacity == 0)
    }

    @Test func leavingAircraftMidRevealFadesFromItsCurrentOpacity() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let label = try reveal(primary)
        traffic.updateHover(.zero, at: start + 1.41)
        let animation = try fade(label)
        #expect(animation.beginTime == start + 1.41)
        let from = try #require(animation.fromValue as? Float)
        #expect(abs(from - 0.5) < 0.0001)
        #expect(animation.toValue as? Float == 0)
        #expect(animation.duration == 0.2)
        #expect(label.isHidden == false)
        traffic.updateHover(.zero, at: start + 1.62)
        #expect(label.isHidden)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func disablingLabelsImmediatelyClearsHoldsAndFades(kind: Marker.Kind) throws {
        let label = try reveal(kind == .aircraft ? primary : alternate)
        traffic.updateHover(.zero, at: start + 2)
        #expect(label.isHidden == false)
        #expect(label.opacity == (kind == .satellite ? 1 : 0))
        traffic.update([primary, alternate], labels: false, at: start + 2.05)
        #expect(label.isHidden)
        #expect(label.animation(forKey: "opacity") == nil)
        #expect(traffic.hasHoverTargets == false)
    }
}
