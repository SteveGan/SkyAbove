import AppKit
import Testing
@testable import SkyAbove

struct FlightMotionTests {
    private let date = Date(timeIntervalSince1970: 1_797_502_052)
    private let map: Projection

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: GeoPoint(latitude: 0, longitude: 0), size: size, span: 640))
    }

    private func flight(heading: Double = 90, speed: Double = 480, longitude: Double = 0.5) -> Flight {
        Flight(id: "1", label: "TEST", heading: heading, observedAt: date,
               origin: GeoPoint(latitude: 0, longitude: longitude), speedKnots: speed)
    }

    private func sample(_ report: Flight, seconds: Double = 0, animated: Bool = true) throws -> Marker {
        try #require(Marker.samples(at: date.addingTimeInterval(seconds), map: map,
                                    flights: [report], satellites: [], animated: animated).first)
    }

    @Test func predictionOverlapsLateTicksWithoutChangingSpeed() throws {
        let report = flight()
        let marker = try sample(report)
        #expect(marker.duration == 1.25)
        let lateTick = Tracking.animationInterval + 0.05
        let next = try sample(report, seconds: lateTick)
        let travel = marker.destination.x - marker.point.x
        let displayed = marker.point.x + travel * lateTick / marker.duration
        #expect(displayed < marker.destination.x)
        #expect(abs(displayed - next.point.x) < 1e-6)
        #expect(marker.correctedDestination(from: marker.point) == marker.destination)
    }

    @Test func correctsTheErrorWhileFlyingForward() throws {
        var displayed = try sample(flight()).point
        displayed.y -= 12
        for tick in 0..<6 {
            let marker = try sample(flight(), seconds: Double(tick))
            let end = marker.correctedDestination(from: displayed)
            #expect(abs(end.x - marker.destination.x) < 1e-6)
            #expect(end.y > displayed.y)
            #expect(end.y < marker.destination.y)
            displayed.x += (end.x - displayed.x) / marker.duration
            displayed.y += (end.y - displayed.y) / marker.duration
            if tick == 0 { #expect(abs(map.origin.y - displayed.y - 8) < 1e-6) }
        }
        #expect(abs(displayed.y - map.origin.y) < 1.1)
    }

    @Test func rearwardCorrectionKeepsForwardProgressInPreviewAndDesktop() throws {
        let marker = try sample(flight())
        let displayed = CGPoint(x: marker.point.x + 5, y: marker.point.y + 3)
        let end = marker.correctedDestination(from: displayed)
        #expect(end.x > displayed.x)
        #expect(end.x - displayed.x < marker.destination.x - marker.point.x)
        #expect(end.y < displayed.y)
        let transform = CGAffineTransform(translationX: 10, y: 20).scaledBy(x: 0.4, y: 0.4)
        let preview = marker.transformed(by: transform)
        let scaled = preview.correctedDestination(from: displayed.applying(transform))
        #expect(abs(scaled.x - end.applying(transform).x) < 1e-6)
        #expect(abs(scaled.y - end.applying(transform).y) < 1e-6)
    }

    @Test func lookAheadStopsAtReportExpiry() throws {
        let report = flight()
        let last = try sample(report, seconds: 59.5)
        #expect(last.duration == 0.5)
        let final = try sample(report, seconds: 60)
        #expect(last.destination == final.point)
        #expect(final.duration == 0)
        let expired = Marker.samples(at: date.addingTimeInterval(60.01), map: map, flights: [report],
                                     satellites: [], animated: true)
        #expect(expired.isEmpty)
    }

    @Test @MainActor func handoffUsesTheSameInstantOnBothAnimations() throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let report = flight()
        let start = CACurrentMediaTime()
        traffic.update([try sample(report)], labels: false, at: start)
        let container = try #require(parent.sublayers?.first?.sublayers?.first)
        let next = try sample(report, seconds: 1.04)
        traffic.update([next], labels: false, at: start + 1.04)
        let move = try #require(container.animation(forKey: "position") as? CABasicAnimation)
        let from = try #require(move.fromValue as? CGPoint)
        #expect(abs(move.beginTime - start - 1.04) < 1e-6)
        #expect(abs(from.x - next.point.x) < 1e-6)
        #expect(abs(container.position.x - next.destination.x) < 1e-6)
    }

    @Test(arguments: [1.0, 10.0])
    @MainActor func restartsAfterLargeJumpOrMissedUpdates(elapsed: Double) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let start = CACurrentMediaTime()
        traffic.update([try sample(flight())], labels: false, at: start)
        let next = try sample(flight(heading: 180, longitude: elapsed == 1 ? -0.5 : 0.6))
        traffic.update([next], labels: false, at: start + elapsed)
        let container = try #require(parent.sublayers?.first?.sublayers?.first)
        let move = try #require(container.animation(forKey: "position") as? CABasicAnimation)
        #expect(move.fromValue as? CGPoint == next.point)
        #expect(container.sublayers?.first?.animation(forKey: "transform.rotation.z") == nil)
    }

    @Test(arguments: [179.0, 181.0])
    @MainActor func turnsThroughSouthAndStopsImmediately(heading: Double) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let start = try sample(flight(heading: heading, speed: 200), animated: false)
        traffic.update([start], labels: true)
        let report = flight(heading: 360 - heading)
        let next = try sample(report)
        traffic.update([next], labels: true)

        let container = try #require(parent.sublayers?.first?.sublayers?.first)
        let pivot = try #require(container.sublayers?.first)
        let icon = try #require(pivot.sublayers?.first)
        let label = try #require(container.sublayers?.last)
        let turn = try #require(pivot.animation(forKey: "transform.rotation.z") as? CABasicAnimation)
        let from = try #require(turn.fromValue as? Double)
        let to = try #require(turn.toValue as? Double)
        #expect(abs((to - from) * 180 / .pi - 2 * (heading - 180)) < 0.01)
        #expect(turn.duration == next.duration)
        #expect(container.animation(forKey: "position")?.duration == next.duration)
        #expect(pivot.sublayers?.count == 1)
        #expect(icon.contents != nil)
        #expect(icon.animation(forKey: "bounds") == nil)
        #expect(label.affineTransform().isIdentity)
        #expect(label.animationKeys() == nil)

        let stopped = try sample(report, animated: false)
        traffic.update([stopped], labels: true, fadeChanges: false)
        #expect(container.position == stopped.point)
        for layer in [container, pivot, icon] {
            #expect(layer.animationKeys()?.isEmpty ?? true)
        }
    }
}
