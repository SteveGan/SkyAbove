import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct SpanningTrafficTests {
    private let a = DisplayInfo(id: "A", name: "A", frame: CGRect(x: -600, y: 0, width: 600, height: 360), scale: 2)
    private let b = DisplayInfo(id: "B", name: "B", frame: CGRect(x: 0, y: -140, width: 360, height: 640), scale: 1)

    @Test func unsupportedPolarScreenDoesNotBreakRemainingSeam() throws {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        let origin = DisplayInfo(id: "first", name: "first", frame: frame, scale: 2)
        let right = DisplayInfo(id: "right", name: "right", frame: frame.offsetBy(dx: 800, dy: 0), scale: 1)
        let above = DisplayInfo(id: "above", name: "above", frame: frame.offsetBy(dx: 0, dy: 800), scale: 2)
        let layout = SpanLayout(displays: [origin, right, above], anchor: frame, sizes: [:])
        let span = try #require(SpanningTraffic(layout: layout, center: GeoPoint(latitude: 84, longitude: 0), span: 180))
        #expect(span.frame == frame.union(right.frame))
        #expect(span.screens == [frame, right.frame])
        #expect(span.focus == CGPoint(x: 400, y: 400))
    }

    @Test(arguments: [true, false])
    func watchlistVisibilityPreservesFollowAndHoverDetails(enabled: Bool) throws {
        let layout = SpanLayout(displays: [a, b], anchor: a.frame, sizes: [:])
        let span = try #require(SpanningTraffic(layout: layout, center: .seattle, span: 180))
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let flight = Flight(id: "abc123", label: "ASA123", heading: 90, observedAt: date,
                            origin: .seattle, speedKnots: 460)
        let entry = try #require(TrafficSubscription(kind: .flight, value: flight.label))
        let settings = Preferences(watchlistEnabled: enabled, subscriptions: [entry])
        let sample = span.sample(at: date, mediaTime: 100, desktops: [], previewIDs: [], settings: settings,
                                 animated: true, flights: [flight], satellites: [], nextMap: span.map,
                                 focusedID: "a" + flight.id)
        let marker = try #require(sample.markers.first)
        #expect(marker.subscriptionLabel == (enabled ? flight.label : nil))
        #expect(marker.hoverDetails == flight.hoverDetails(for: settings.units))
        #expect(marker.point == span.focus)
        #expect(marker.destination == span.focus)
    }

    @Test func bothDisplaysDrawEveryObjectAndExcludeTheGap() throws {
        let layout = SpanLayout(displays: [a, b], anchor: a.frame, sizes: [:])
        let span = try #require(SpanningTraffic(layout: layout, center: .seattle, span: 180))
        let root = CALayer()
        root.frame = span.map.bounds
        let layer = TrafficLayer(parent: root, scale: 1, palette: .pacific)
        layer.displayBounds = span.screens
        let gap = span.map.coordinate(at: CGPoint(x: 200, y: 30))
        let hidden = try #require(Marker(id: "gap", label: "Out", kind: .aircraft,
                                         current: gap, previous: gap, map: span.map))
        var visible = [Marker]()
        for screen in span.screens {
            for index in 0..<120 {
                let x = screen.minX + (CGFloat(index % 12) + 0.5) * screen.width / 12
                let y = screen.minY + (CGFloat(index / 12) + 0.5) * screen.height / 10
                let point = span.map.coordinate(at: CGPoint(x: x, y: y))
                let kind: Marker.Kind = index.isMultiple(of: 2) ? .aircraft : .satellite
                let marker = try #require(Marker(id: String(visible.count), label: "In", kind: kind,
                                                 current: point, previous: point, map: span.map))
                visible.append(marker)
            }
        }
        try #require(visible.count == 240)
        let shown = layer.update([hidden] + visible, labels: true, fadeChanges: false)
        #expect(shown.map(\.id) == visible.map(\.id))
        #expect(layer.trackedIDs == Set(visible.map(\.id)))
        let icons = try #require(root.sublayers?.first?.sublayers)
        #expect(icons.count == visible.count)
        #expect(icons.allSatisfy { $0.isHidden == false && $0.opacity == 1 })
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func bothLayersUseOneMoveAcrossSeamEvenAfterReveal(reveal: Bool) async throws {
        _ = NSApplication.shared
        let atlas = try MapData()
        let center = GeoPoint(latitude: 0, longitude: 0)
        let layout = SpanLayout(displays: [a, b], anchor: a.frame, sizes: [:])
        let span = try #require(SpanningTraffic(layout: layout, center: center, span: 180))
        let settings = Preferences(span: 180, placeNames: false, fixedCenter: center)
        let image = try #require(Canvas.image(size: CGSize(width: 32, height: 32), scale: 1) { _ in })
        let desktops = [a, b].map { screen in
            let desktop = Desktop(display: screen, imagery: AppleImagery { _, _, _ in image })
            desktop.window.alphaValue = 0
            return desktop
        }
        defer { desktops.forEach { $0.close() } }
        for desktop in desktops {
            await withCheckedContinuation { signal in
                desktop.reload(atlas: atlas, center: center, settings: settings, appearance: MapAppearance(.satellite),
                               allowNetwork: true, layout: layout, canvas: span.frame) { signal.resume() }
            }
        }
        span.alignLabels(on: desktops)
        let date = Date(timeIntervalSince1970: 1_797_502_052)
        let entry = span.map.coordinate(at: CGPoint(x: a.frame.width - 0.45, y: span.focus.y))
        let report = Flight(id: "A1", label: "Fly", heading: 90, observedAt: date, origin: entry, speedKnots: 600)
        let overlays = try desktops.map { try #require($0.window.contentView?.layer?.sublayers?.last) }
        #expect(overlays[0].frame == CGRect(x: 0, y: -140, width: 960, height: 640))
        #expect(overlays[1].frame == CGRect(x: -600, y: 0, width: 960, height: 640))
        func tick(_ t: Double, _ flight: Flight) -> [Int] {
            let time = date.addingTimeInterval(t)
            let sample = span.sample(at: time, mediaTime: 100 + t, desktops: desktops, previewIDs: [],
                                     settings: settings, animated: true, flights: [flight], satellites: [])
            return desktops.map { desktop in
                desktop.refresh(at: time, animated: true, fadeChanges: true, flights: [], satellites: [],
                                settings: settings, mediaTime: 100 + t, shared: sample).count
            }
        }
        CATransaction.begin()
        defer { CATransaction.commit() }
        #expect(tick(0, report) == [1, 0])
        let first = try #require(overlays[0].sublayers?.first)
        let initialMove = try #require(first.animation(forKey: "position") as? CABasicAnimation)
        let start = try #require(initialMove.fromValue as? CGPoint)
        let end = try #require(initialMove.toValue as? CGPoint)
        #expect(start.x < 600 && end.x > 600)
        let neighbor = try #require(overlays[1].sublayers?.first)
        if reveal {
            desktops[1].setCovered(true)
            desktops[1].setCovered(false)
        }
        // A new observation disagrees with the previous interpolated track.
        let correction = Flight(id: report.id, label: report.label, heading: 90, observedAt: date,
                                origin: entry.moved(bearing: 90, kilometers: 3), speedKnots: 600)
        #expect(tick(1, correction) == [0, 1])
        let second = try #require(overlays[1].sublayers?.first)
        #expect((second === neighbor) == !reveal)
        #expect(overlays[0].sublayers?.first === first)
        let left = try #require(first.animation(forKey: "position") as? CABasicAnimation)
        let right = try #require(second.animation(forKey: "position") as? CABasicAnimation)
        #expect(left.fromValue as? CGPoint == right.fromValue as? CGPoint)
        #expect(left.toValue as? CGPoint == right.toValue as? CGPoint)
        #expect(left.beginTime == right.beginTime)
        #expect(abs((try #require(left.fromValue as? CGPoint)).x - 600) < 1)
        #expect(second.opacity == 1)
        let entryFade = second.animation(forKey: "opacity")
        #expect(entryFade == nil || entryFade?.beginTime == 100)
    }
}
