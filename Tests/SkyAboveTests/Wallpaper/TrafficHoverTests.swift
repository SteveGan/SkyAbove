import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct TrafficHoverTests {
    private let map: Projection
    private let parent = CALayer()
    private let traffic: TrafficLayer
    private let start: CFTimeInterval = 1

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        parent.frame = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
    }

    private func marker(_ kind: Marker.Kind, _ id: String, x: Double, y: Double = 200,
                        travel: Double = 0) throws -> Marker {
        let current = map.coordinate(at: CGPoint(x: x, y: y))
        return try #require(Marker(id: id, label: id, kind: kind, current: current, previous: current, map: map,
                                   duration: travel == 0 ? 0 : 1,
                                   predicted: map.coordinate(at: CGPoint(x: x + travel, y: y))))
    }

    private func label(at point: CGPoint) throws -> CALayer {
        let group = try #require(parent.sublayers?.first?.sublayers?.first { $0.position == point })
        return try #require(group.sublayers?.last)
    }

    private func beginHover(_ point: CGPoint) {
        traffic.updateHover(.zero, at: start - 0.04)
        traffic.updateHover(point, at: start)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func waitsForIntentAndKeepsOnlyTheSatelliteDelayWithFadesDisabled(kind: Marker.Kind) throws {
        let item = try marker(kind, "A", x: 400)
        traffic.update([item], labels: true, fadeChanges: false, at: start - 0.1)
        let name = try label(at: item.point)
        #expect(name.isHidden)
        beginHover(item.point)
        #expect(name.isHidden)
        let nearby = CGPoint(x: item.point.x + 2, y: item.point.y + 1)
        traffic.updateHover(nearby, at: start + 0.15)
        traffic.updateHover(item.point, at: start + 0.299)
        #expect(name.isHidden)
        traffic.updateHover(nearby, at: start + 0.300)
        #expect(name.isHidden == false)
        traffic.updateHover(.zero, at: start + 0.5)
        if kind == .satellite {
            #expect(name.isHidden == false)
            traffic.updateHover(.zero, at: start + 1.499)
            #expect(name.isHidden == false)
            #expect(name.opacity == 1)
            traffic.updateHover(.zero, at: start + 1.500)
        }
        #expect(name.isHidden)
        #expect(name.animationKeys()?.isEmpty ?? true)
        traffic.updateHover(item.point, at: start + 1.6)
        #expect(name.isHidden)
        traffic.updateHover(item.point, at: start + 1.91)
        #expect(name.isHidden == false)
        traffic.updateHover(nil, at: start + 1.92)
        #expect(name.isHidden)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func quickPassCannotCarryTimeIntoTheNextVisit(kind: Marker.Kind) throws {
        let item = try marker(kind, "A", x: 400)
        traffic.update([item], labels: true, at: start - 0.1)
        let name = try label(at: item.point)
        beginHover(item.point)
        traffic.updateHover(.zero, at: start + 0.15)
        traffic.updateHover(item.point, at: start + 0.2)
        traffic.updateHover(item.point, at: start + 0.4)
        #expect(name.isHidden)
        traffic.updateHover(.zero, at: start + 0.41)
        traffic.updateHover(.zero, at: start + 1)
        #expect(name.isHidden)
        #expect(name.contents == nil)
    }

    @Test func flightDetailsFollowNewReportsWhileHoveredAndHideImmediatelyOnExit() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func sample(_ speed: Double) throws -> Marker {
            let flight = Flight(id: "abcd12", label: "UAL123", heading: 90, observedAt: date,
                                origin: .seattle, speedKnots: speed, typeCode: "B738", altitudeFeet: 35_000)
            return try #require(Marker.samples(at: date, map: map, flights: [flight], satellites: []).first)
        }
        let first = try sample(459)
        #expect(first.hoverLabel == "UAL123 · B738\n10,668 m · 850 km/h")
        traffic.update([first], labels: true, fadeChanges: false, at: start - 0.1)
        let label = try label(at: first.point)
        beginHover(first.point)
        traffic.updateHover(first.point, at: start + 0.3)
        #expect(label.isHidden == false)
        #expect(label.bounds.height == 40)
        let image = try #require(label.contents)
        traffic.update([try sample(461)], labels: true, fadeChanges: false, at: start + 1)
        #expect(label.isHidden == false)
        #expect(label.contents as AnyObject !== image as AnyObject)
        traffic.updateHover(.zero, at: start + 1.1)
        #expect(label.isHidden)
    }

    @Test func switchingUnitsUpdatesTheOpenCardWithoutANewReport() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let flight = Flight(id: "abcd12", label: "UAL123", heading: 90, observedAt: date,
                            origin: .seattle, speedKnots: 459, typeCode: "B738", altitudeFeet: 35_000)
        func sample(_ units: DisplayUnits) throws -> Marker {
            try #require(Marker.samples(at: date, map: map, flights: [flight], satellites: [], units: units).first)
        }
        let metric = try sample(.metric)
        traffic.update([metric], labels: true, fadeChanges: false, at: start - 0.1)
        let card = try label(at: metric.point)
        beginHover(metric.point)
        traffic.updateHover(metric.point, at: start + 0.3)
        let metricImage = try #require(card.contents)
        let imperial = try sample(.imperial)
        #expect(imperial.hoverLabel == "UAL123 · B738\n35,000 ft · 528 mph")
        #expect(imperial.point == metric.point)
        traffic.update([imperial], labels: true, fadeChanges: false, at: start + 0.5)
        #expect(card.isHidden == false)
        let imperialImage = try #require(card.contents)
        #expect(imperialImage as AnyObject !== metricImage as AnyObject)
    }

    @Test(arguments: [false, true])
    func satelliteMatchesOriginalTextAndHalo(lightExplore: Bool) throws {
        let item = try marker(.satellite, "STARLINK-3219", x: 420)
        let root = CALayer()
        root.bounds = map.bounds
        let layer = TrafficLayer(parent: root, scale: 2, palette: .pacific, lightExplore: lightExplore)
        layer.update([item], labels: true, fadeChanges: false, at: start - 0.1)
        let name = try #require(root.sublayers?.first?.sublayers?.first?.sublayers?.last)
        layer.updateHover(.zero, at: start - 0.04)
        layer.updateHover(item.point, at: start)
        layer.updateHover(item.point, at: start + 0.3)
        #expect(name.isHidden == false)
        #expect(name.bounds.height == 20)
        let color = Palette.pacific.trafficColors(lightExplore: lightExplore).satellite
        let expected = try #require(Sprite.label(item.label, color: color, scale: 2, lightExplore: lightExplore))
        let reference = CALayer()
        reference.bounds.size = CGSize(width: Double(expected.width) / 2, height: Double(expected.height) / 2)
        reference.contents = expected
        #expect(name.bounds.size == reference.bounds.size)
        func pixels(_ label: CALayer) throws -> Data {
            let image = try #require(Canvas.image(size: label.bounds.size, scale: 2) { label.render(in: $0) })
            let raw = try #require(image.dataProvider?.data as Data?)
            // Bitmap contexts can pad rows. Only compare the rendered pixels.
            let width = image.width * image.bitsPerPixel / 8
            var pixels = Data()
            for row in 0..<image.height {
                let offset = row * image.bytesPerRow
                pixels.append(raw[offset..<(offset + width)])
            }
            return pixels
        }
        let actual = try pixels(name)
        let original = try pixels(reference)
        #expect(actual == original)
    }

    @Test func arrivingTrafficNeedsFreshPointerMovementAfterAnEmptyMap() throws {
        let item = try marker(.satellite, "S", x: 200)
        traffic.update([item], labels: true, at: start)
        traffic.updateHover(.zero, at: start)
        traffic.update([], labels: true, at: start + 1)
        traffic.update([item], labels: true, at: start + 4)
        let name = try label(at: item.point)
        traffic.updateHover(item.point, at: start + 4)
        traffic.updateHover(item.point, at: start + 4.4)
        #expect(name.isHidden)
        traffic.updateHover(.zero, at: start + 4.5)
        traffic.updateHover(item.point, at: start + 4.6)
        traffic.updateHover(item.point, at: start + 4.91)
        #expect(name.isHidden == false)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func aPassingIconDoesNotTriggerUnderAStationaryPointer(kind: Marker.Kind) throws {
        let moving = try marker(kind, "MOVING", x: 150, travel: 40)
        traffic.update([moving], labels: true, at: start)
        let name = try label(at: moving.destination)
        let cursor = CGPoint(x: 170, y: 200)
        for step in 0...20 {
            traffic.updateHover(cursor, at: start + Double(step) * 0.05)
            #expect(name.isHidden)
        }
        #expect(name.contents == nil)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func movingOutFromUnderThePointerUsesTheSameTimingAsPointerExit(kind: Marker.Kind) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let moving = try marker(kind, "MOVING", x: 150, travel: 40)
        traffic.update([moving], labels: true, at: start)
        let name = try label(at: moving.destination)
        let icon = try #require(name.superlayer)
        let cursor = CGPoint(x: 160, y: 200)
        traffic.updateHover(.zero, at: start)
        traffic.updateHover(cursor, at: start + 0.1)
        traffic.updateHover(cursor, at: start + 0.41)
        #expect(name.isHidden == false)
        let anchor = try #require(name.superlayer)
        let flight = try #require(icon.animation(forKey: "position") as? CABasicAnimation)
        let follow = try #require(anchor.animation(forKey: "position") as? CABasicAnimation)
        #expect(anchor !== icon)
        #expect(anchor.position == icon.position)
        #expect(follow.beginTime == flight.beginTime)
        #expect(follow.duration == flight.duration)
        #expect(follow.fromValue as? CGPoint == flight.fromValue as? CGPoint)
        #expect(follow.toValue as? CGPoint == flight.toValue as? CGPoint)
        traffic.updateHover(cursor, at: start + 0.75)
        #expect(name.isHidden == false)
        let fadeAt = kind == .satellite ? start + 1.75 : start + 0.75
        if kind == .satellite {
            traffic.updateHover(cursor, at: fadeAt - 0.001)
            #expect(name.opacity == 1)
            traffic.updateHover(cursor, at: fadeAt)
        }
        #expect(name.isHidden == false)
        #expect(name.opacity == 0)
        let fades = name.animationKeys()?.compactMap { name.animation(forKey: $0) as? CAPropertyAnimation }
        let fade = try #require(fades?.first { $0.keyPath == "opacity" })
        #expect(abs(fade.duration - 0.2) < 1e-6)
        traffic.updateHover(cursor, at: fadeAt + 0.199)
        #expect(name.isHidden == false)
        traffic.updateHover(cursor, at: fadeAt + 0.21)
        #expect(name.isHidden)
        #expect(anchor.superlayer == nil)
        #expect(name.superlayer === icon)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func positionCorrectionStartsExitAtRefreshWithoutWaitingForPointerMovement(kind: Marker.Kind) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let item = try marker(kind, "A", x: 300)
        let shifted = try marker(kind, "A", x: 420)
        traffic.update([item], labels: true, at: start)
        let name = try label(at: item.point)
        beginHover(item.point)
        traffic.updateHover(item.point, at: start + 0.31)
        #expect(name.isHidden == false)
        traffic.update([shifted], labels: true, at: start + 1)
        if kind == .satellite {
            #expect(name.opacity == 1)
            traffic.update([shifted], labels: true, at: start + 2)
        }
        let fadeAt = kind == .satellite ? start + 2 : start + 1
        #expect(name.opacity == 0)
        #expect(name.animation(forKey: "opacity")?.beginTime == fadeAt)
        traffic.updateHover(item.point, at: fadeAt + 0.21)
        #expect(name.isHidden)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func hoverStaysAboveNewTrafficOnEverySide(kind: Marker.Kind) throws {
        let item = try marker(kind, "TARGET", x: 400)
        traffic.update([item], labels: true, fadeChanges: false, at: start - 0.1)
        let name = try label(at: item.point)
        let iconGroup = try #require(name.superlayer)
        let root = try #require(iconGroup.superlayer)
        beginHover(item.point)
        traffic.updateHover(item.point, at: start + 0.31)

        // Force an overlap regardless of which side the layout chooses.
        let neighbors = try [
            marker(.satellite, "E", x: 432), marker(.satellite, "W", x: 368),
            marker(.satellite, "N", x: 400, y: 230), marker(.satellite, "S", x: 400, y: 170)
        ]
        traffic.update(neighbors + [item], labels: true, fadeChanges: false, at: start + 1)
        let frame = root.convert(name.bounds, from: name)
        try #require(neighbors.contains { frame.contains($0.point) })
        let neighbor = try #require(root.sublayers?.first { $0.position == neighbors[0].point })
        let overlay = try #require(name.superlayer)
        #expect(name.isHidden == false)
        #expect(root.sublayers?.last === overlay)
        #expect(overlay.zPosition > neighbor.zPosition)
        #expect(iconGroup.zPosition <= neighbor.zPosition)
        if kind == .satellite {
            #expect(name.backgroundColor != nil)
            traffic.update([item], labels: true, fadeChanges: false, at: start + 1.5)
            #expect(name.backgroundColor == nil)
        }

        traffic.update([], labels: false, fadeChanges: false, at: start + 2)
        #expect(root.sublayers?.isEmpty != false)
    }

    @Test func switchingTargetsCrossfadesOnlyAfterTheNewDwell() throws {
        let a = try marker(.aircraft, "A", x: 220)
        let b = try marker(.satellite, "B", x: 520)
        traffic.update([a, b], labels: true, at: start - 0.1)
        let first = try label(at: a.point)
        let second = try label(at: b.point)
        beginHover(a.point)
        traffic.updateHover(b.point, at: start + 0.2)
        traffic.updateHover(b.point, at: start + 0.4)
        #expect(first.isHidden && second.isHidden)
        traffic.updateHover(b.point, at: start + 0.51)
        #expect(second.isHidden == false)
        traffic.updateHover(a.point, at: start + 0.52)
        traffic.updateHover(a.point, at: start + 0.81)
        #expect(first.isHidden)
        #expect(second.isHidden == false)
        #expect(second.opacity == 1)
        traffic.updateHover(a.point, at: start + 0.83)
        #expect(first.isHidden == false)
        #expect(first.opacity == 1)
        #expect(second.isHidden == false)
        #expect(second.opacity == 0)
        let current = try #require(first.superlayer)
        let fading = try #require(second.superlayer)
        #expect(current.zPosition > fading.zPosition)
        #expect(fading.zPosition > 1)
        #expect(current.superlayer?.sublayers?.last === current)
        traffic.updateHover(a.point, at: start + 1.04)
        #expect(second.isHidden)
        #expect(first.isHidden == false)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func coveredPointsCannotRevealOrKeepLabels(kind: Marker.Kind) throws {
        let item = try marker(kind, "A", x: 400)
        traffic.update([item], labels: true, at: start - 0.1)
        let name = try label(at: item.point)
        traffic.updateHover(.zero, at: start - 0.04) {
            Issue.record("Checked a window without hitting an icon")
            return true
        }
        traffic.updateHover(item.point, at: start) { false }
        traffic.updateHover(item.point, at: start + 0.31) { false }
        #expect(name.isHidden)
        traffic.updateHover(.zero, at: start + 0.4)
        traffic.updateHover(item.point, at: start + 0.5)
        traffic.updateHover(item.point, at: start + 0.81)
        #expect(name.isHidden == false)
        traffic.updateHover(item.point, at: start + 0.82) { false }
        #expect(name.isHidden)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func refreshKeepsTheDelayForTheSameIDAndDisablingLabelsCancelsIt(kind: Marker.Kind) throws {
        let item = try marker(kind, "A", x: 400)
        let moved = try marker(kind, "A", x: 402)
        traffic.update([item], labels: true, at: start - 0.1)
        let name = try label(at: item.point)
        beginHover(item.point)
        traffic.update([moved], labels: true, at: start + 0.2)
        traffic.updateHover(moved.point, at: start + 0.31)
        #expect(name.isHidden == false)
        traffic.update([moved], labels: false, at: start + 0.4)
        #expect(name.isHidden)
        #expect(traffic.hasHoverTargets == false)
        traffic.update([moved], labels: true, at: start + 1)
        traffic.updateHover(moved.point, at: start + 1.1)
        traffic.updateHover(moved.point, at: start + 1.5)
        #expect(name.isHidden)
    }

    @Test func nearestVisibleIconWinsWithSatellitesOnTopAtATie() throws {
        let a = try marker(.aircraft, "A", x: 400)
        let b = try marker(.satellite, "S", x: 410)
        traffic.update([a, b], labels: true, at: start - 0.1)
        let plane = try label(at: a.point)
        let satellite = try label(at: b.point)
        beginHover(a.point)
        traffic.updateHover(a.point, at: start + 0.3)
        #expect(plane.isHidden == false)
        #expect(satellite.isHidden)
        traffic.updateHover(.zero, at: start + 0.5)
        let crossing = try marker(.satellite, "S", x: 400)
        traffic.update([crossing, a], labels: true, at: start + 1)
        traffic.updateHover(a.point, at: start + 1)
        traffic.updateHover(a.point, at: start + 1.31)
        #expect(plane.opacity == 0)
        #expect(satellite.isHidden == false)
        traffic.updateHover(a.point, at: start + 1.52)
        #expect(plane.isHidden)
        #expect(satellite.isHidden == false)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func hoveredTargetKeepsItsLabelInDenseTraffic(kind: Marker.Kind) throws {
        let item = try marker(kind, "A", x: 200)
        traffic.update([item], labels: true, at: start - 0.1)
        let name = try label(at: item.point)
        beginHover(item.point)
        traffic.updateHover(item.point, at: start + 0.3)
        let others = try (0..<100).map { try marker(.aircraft, "F\($0)", x: 300 + Double($0)) }
        traffic.update(others + [item], labels: true, fadeChanges: false, at: start + 1)
        #expect(traffic.trackedIDs.count == others.count + 1)
        #expect(name.superlayer?.superlayer != nil)
        #expect(name.isHidden == false)
    }

    @Test func satelliteNameKeepsItsBadgePositionUnlessTheTrackCrossesIt() {
        let layout = HoverLayout(bounds: map.bounds, cities: [], targets: [])
        let point = CGPoint(x: 350, y: 250)
        let size = CGSize(width: 110, height: 20)
        let left = CGPoint(x: -129, y: 0)
        let clear = layout.placement(for: size, at: point, movingTo: point, preferredOffset: left)
        #expect(clear.offset == left)

        let path = CGMutablePath()
        path.move(to: point)
        path.addLine(to: CGPoint(x: 0, y: point.y))
        let avoiding = layout.placement(for: size, at: point, movingTo: point,
                                        avoiding: path, preferredOffset: left)
        #expect(avoiding.offset == CGPoint(x: 19, y: 0))
    }

    @Test(arguments: [CGPoint(x: 1, y: 1), CGPoint(x: 1199, y: 899), CGPoint(x: 1199, y: 1), CGPoint(x: 1, y: 899)])
    func labelsStayWithinTheMapAtTheEdges(_ point: CGPoint) throws {
        let sample = try marker(.satellite, "STARLINK-3219", x: point.x, y: point.y)
        traffic.update([sample], labels: true, at: start - 0.1)
        let label = try label(at: sample.point)
        let origin = CGPoint(x: 600, y: 450)
        traffic.updateHover(origin, at: start - 0.04)
        traffic.updateHover(point, at: start)
        traffic.updateHover(point, at: start + 0.3)
        #expect(label.isHidden == false)
        let frame = parent.convert(label.bounds, from: label)
        #expect(map.bounds.contains(frame))
        #expect(frame.contains(point) == false)
    }
}
