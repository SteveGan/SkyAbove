import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct TrafficEfficiencyTests {
    private let map: Projection
    private let parent = CALayer()
    private let traffic: TrafficLayer
    private let start = CACurrentMediaTime()

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        parent.bounds = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
    }

    @Test func clippedReportsSkipOtherPositionsButDepartingIconsStillSampleThem() {
        let outside = map.coordinate(at: CGPoint(x: -2, y: 400))
        var calls = 0
        func position() -> GeoPoint {
            calls += 1
            return outside
        }
        func marker(continuing: Set<String>) -> Marker? {
            Marker(id: "1", label: "TEST", kind: .aircraft, current: outside, previous: position(),
                   map: map, duration: 1, predicted: position(), continuing: continuing)
        }
        #expect(marker(continuing: []) == nil)
        #expect(calls == 0)
        #expect(marker(continuing: ["a1"]) != nil)
        #expect(calls == 2)
    }

    @Test func aSecondTurnStartsFromTheInterpolatedHeading() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        func sample(_ heading: Double) throws -> Marker {
            try #require(Marker(id: "1", label: "TEST", kind: .aircraft, current: map.center,
                                previous: map.center, map: map, duration: 1, stationaryHeading: heading))
        }
        traffic.update([try sample(0)], labels: true, at: start)
        traffic.update([try sample(90)], labels: true, at: start + 1)
        traffic.update([try sample(120)], labels: true, at: start + 1.5)
        let heading = try #require(parent.sublayers?.first?.sublayers?.first?.sublayers?.first)
        let turn = try #require(heading.animation(forKey: "transform.rotation.z") as? CABasicAnimation)
        let from = try #require(turn.fromValue as? Double)
        let to = try #require(turn.toValue as? Double)
        #expect(abs(from + .pi / 4) < 1e-6)
        #expect(abs(to + 2 * .pi / 3) < 1e-6)
    }

    @Test func overlappingMovesKeepIndependentPositionsAndDurations() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        func plane(_ id: String, x: Double, duration: Double) throws -> Marker {
            let point = map.coordinate(at: CGPoint(x: x, y: 400))
            let destination = map.coordinate(at: CGPoint(x: x + 20, y: 400))
            return try #require(Marker(id: id, label: id, kind: .aircraft, current: point, previous: point,
                                       map: map, duration: duration, predicted: destination))
        }
        let samples = try [plane("1", x: 100, duration: 1.25), plane("2", x: 500, duration: 0.5)]
        traffic.update(samples, labels: true, at: start)
        let objects = try #require(parent.sublayers?.first?.sublayers)
        for sample in samples {
            let item = try #require(objects.first { $0.position == sample.destination })
            let move = try #require(item.animation(forKey: "position") as? CABasicAnimation)
            #expect(move.fromValue as? CGPoint == sample.point)
            #expect(move.toValue as? CGPoint == sample.destination)
            #expect(move.duration == sample.duration)
        }
    }

    @Test func finishedHoverReleasesTheCardAndASecondVisitRebuildsIt() throws {
        let report = Flight(id: "1", label: "TEST", heading: 0, observedAt: .now, origin: map.center, speedKnots: 180)
        let sample = try #require(Marker.samples(at: report.observedAt, map: map, flights: [report], satellites: []).first)
        traffic.update([sample], labels: true, at: start)
        let card = try #require(parent.sublayers?.first?.sublayers?.first?.sublayers?.last)
        traffic.updateHover(.zero, at: start)
        for offset in [0.0, 1.0] {
            let time = start + offset
            traffic.updateHover(sample.point, at: time + 0.1)
            traffic.updateHover(sample.point, at: time + 0.41)
            #expect(traffic.hoverIsActive)
            #expect(card.contents != nil)
            traffic.updateHover(.zero, at: time + 0.5)
            #expect(card.contents != nil)
            traffic.updateHover(.zero, at: time + 0.71)
            #expect(card.contents == nil)
        }
    }
}
