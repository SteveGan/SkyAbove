import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct TrafficFadeTests {
    private let map: Projection
    private let parent = CALayer()
    private let traffic: TrafficLayer
    private let start = CACurrentMediaTime()

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        parent.frame = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific, labelMode: .automatic)
    }

    private func marker(_ kind: Marker.Kind, duration: Double = 1) throws -> Marker {
        let point = map.coordinate(at: CGPoint(x: 300, y: 400))
        let previous = map.coordinate(at: CGPoint(x: 240, y: 400))
        return try #require(Marker(id: "1", label: "TEST", kind: kind, current: point,
                                   previous: previous, map: map, duration: duration))
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func iconAndNameShareOneFade(kind: Marker.Kind) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let sample = try marker(kind)
        traffic.update([sample], labels: true, at: start)
        let root = try #require(parent.sublayers?.first)
        let group = try #require(root.sublayers?.first)
        let heading = try #require(group.sublayers?.first)
        let name = try #require(group.sublayers?.last)
        let incoming = try #require(group.animation(forKey: "opacity") as? CABasicAnimation)
        #expect(incoming.fromValue as? Float == 0)
        #expect(incoming.toValue as? Float == 1)
        #expect(incoming.duration > 0)
        #expect(group.opacity == 1)

        traffic.update([], labels: true, at: start + 1)
        #expect(group.superlayer === root)
        let outgoing = try #require(group.animation(forKey: "opacity") as? CABasicAnimation)
        #expect(outgoing.fromValue as? Float == 1)
        #expect(outgoing.toValue as? Float == 0)
        #expect(outgoing.duration == incoming.duration)
        #expect(group.opacity == 0)
        #expect(heading.sublayers?.count == 1)
        let icon = try #require(heading.sublayers?.first)
        for part in [icon, name] {
            #expect(part.contents != nil)
            #expect(part.isHidden == false)
            #expect(part.opacity == 1)
        }
    }

    @Test func rapidReversalContinuesAtCurrentOpacityWithoutDuplicatingLayers() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let sample = try marker(.aircraft)
        traffic.update([sample], labels: true, at: start)
        let root = try #require(parent.sublayers?.first)
        let group = try #require(root.sublayers?.first)
        let duration = try #require(group.animation(forKey: "opacity")?.duration)

        traffic.update([], labels: true, at: start + duration / 2)
        let outgoing = try #require(group.animation(forKey: "opacity") as? CABasicAnimation)
        let from = try #require(outgoing.fromValue as? Float)
        #expect(abs(from - 0.5) < 0.001)
        traffic.update([], labels: true, at: outgoing.beginTime + outgoing.duration / 4)
        #expect(group.animation(forKey: "opacity")?.beginTime == outgoing.beginTime)

        let reentry = outgoing.beginTime + outgoing.duration / 2
        traffic.update([sample], labels: true, at: reentry)
        let incoming = try #require(group.animation(forKey: "opacity") as? CABasicAnimation)
        let resumed = try #require(incoming.fromValue as? Float)
        #expect(abs(resumed - 0.25) < 0.001)
        #expect(incoming.toValue as? Float == 1)
        #expect(root.sublayers?.count == 1)
        #expect(group.superlayer === root)
    }

    @Test func stationaryRefreshDoesNotRestartOrCancelEntry() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let sample = try marker(.satellite, duration: 0)
        traffic.update([sample], labels: false, at: start)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let entry = try #require(group.animation(forKey: "opacity"))
        traffic.update([sample], labels: false, at: start + entry.duration / 2)
        #expect(group.animation(forKey: "opacity")?.beginTime == entry.beginTime)
        #expect(group.sublayers?.last?.isHidden == true)
    }

    @Test func aircraftKeepsMovingWhilePartlyClipped() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let location = map.coordinate(at: CGPoint(x: map.bounds.maxX - 0.2, y: 400))
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let flight = Flight(id: "edge", label: "EDGE", heading: 90, observedAt: date,
                            origin: location, speedKnots: 480)
        func samples(_ seconds: Double) -> [Marker] {
            Marker.samples(at: date.addingTimeInterval(seconds), map: map,
                           flights: [flight], satellites: [], animated: true, continuing: traffic.trackedIDs)
        }
        traffic.update(samples(0), labels: true, at: start)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let entry = try #require(group.animation(forKey: "opacity"))
        let firstEnd = group.position
        traffic.update(samples(1), labels: true, at: start + 1)
        #expect(group.superlayer != nil)
        #expect(group.opacity == 1)
        #expect(group.animation(forKey: "opacity")?.beginTime == entry.beginTime)
        #expect(group.position.x > firstEnd.x)
        #expect(group.position.x > map.bounds.maxX)
        for tick in 2...45 {
            traffic.update(samples(Double(tick)), labels: true, at: start + Double(tick))
        }
        #expect(group.superlayer == nil)
        #expect(group.opacity == 1)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func croppedPreviewClipsOnlyDepartingIcons(kind: Marker.Kind) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let preview = CALayer()
        preview.bounds = CGRect(x: 0, y: 0, width: 240, height: 200)
        let overlay = TrafficLayer(parent: preview, scale: 2, palette: .pacific, labelMode: .preview)
        let sample = try marker(kind)
        func at(_ x: CGFloat) -> Marker {
            sample.transformed(by: CGAffineTransform(translationX: x - sample.point.x, y: 100 - sample.point.y))
        }
        let root = try #require(preview.sublayers?.first)
        #expect(root.masksToBounds)
        overlay.update([at(-3)], labels: false, at: start)
        #expect(root.sublayers?.isEmpty ?? true)
        overlay.update([at(3)], labels: false, at: start + 1)
        let group = try #require(root.sublayers?.first)
        let fade = try #require(group.animation(forKey: "opacity") as? CABasicAnimation)
        #expect(fade.fromValue as? Float == 0)
        #expect(fade.toValue as? Float == 1)
        overlay.update([at(-3)], labels: false, at: start + 2)
        #expect(group.superlayer === root)
        #expect(group.opacity == 1)
        #expect(group.animation(forKey: "opacity")?.beginTime == fade.beginTime)
        #expect(group.position.x < 3)
    }

    @Test func changingReportsFadesOnlyTheReplacedMarkers() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let markers = try (0..<100).map { i in
            let point = map.coordinate(at: CGPoint(x: 200 + i, y: 400))
            return try #require(Marker(id: String(i), label: "TEST", kind: .aircraft,
                                       current: point, previous: point, map: map, duration: 1))
        }
        traffic.update(Array(markers.dropLast()), labels: false, at: start)
        let root = try #require(parent.sublayers?.first)
        let firstBatch = try #require(root.sublayers)
        try #require(firstBatch.count == markers.count - 1)
        let departing = try #require(firstBatch.first { $0.position == markers[0].point })
        traffic.update(Array(markers.dropFirst()), labels: false, at: start + 1)
        let arriving = try #require(root.sublayers?.first { $0.position == markers[firstBatch.count].point })
        #expect(departing.superlayer === root)
        #expect(departing.opacity == 0)
        #expect(arriving.opacity == 1)
        #expect(arriving.animation(forKey: "opacity")?.beginTime == start + 1)
        #expect(departing.animation(forKey: "opacity")?.beginTime == start + 1)
        for group in firstBatch where group !== departing {
            #expect(group.animation(forKey: "opacity")?.beginTime != start + 1)
        }
    }

    @Test func disconnectDuringMapReplacementClearsTheOutgoingOverlay() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let old = try #require(parent.sublayers?.first)
        traffic.update([try marker(.satellite)], labels: true, at: start)
        traffic.remove()
        let replacement = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        #expect(old.superlayer === parent)
        replacement.update([], labels: false, fadeChanges: false, at: start + 0.1)
        #expect(old.superlayer == nil)
        #expect(parent.sublayers?.count == 1)
    }

    @Test func disabledFadesDrawImmediatelyAndClearPendingExits() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let sample = try marker(.aircraft, duration: 0)
        traffic.update([sample], labels: true, fadeChanges: false, at: start)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        #expect(group.opacity == 1)
        #expect(group.animation(forKey: "opacity") == nil)
        traffic.update([], labels: true, at: start + 1)
        #expect(group.superlayer != nil)
        traffic.update([], labels: true, fadeChanges: false, at: start + 1.1)
        #expect(group.superlayer == nil)
    }
}
