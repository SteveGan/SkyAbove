import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct SatelliteTrackTests {
    private let date = Date(timeIntervalSince1970: 1_797_502_052)
    private let size = CGSize(width: 1280, height: 800)
    private let satellite: Satellite
    private let map: Projection

    init() throws {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15.499, eccentricity: 0.0007,
                                                inclination: 51.63, node: 116, perigee: 137,
                                                anomaly: 302, bStar: 0.0001))
        let object = Satellite(id: "25544", label: "ISS", epoch: date, orbit: orbit)
        let location = try #require(object.position(at: date))
        satellite = object
        map = try #require(Projection(mercatorCenter: location, size: size, span: 640))
    }

    private func sample(at seconds: Double = 0, animated: Bool = false) throws -> Marker {
        let samples = Marker.samples(at: date.addingTimeInterval(seconds), map: map,
                                     flights: [], satellites: [satellite], animated: animated)
        return try #require(samples.first)
    }

    private func points(on path: CGPath) -> [CGPoint] {
        var points = [CGPoint]()
        path.applyWithBlock { element in points.append(element.pointee.points[0]) }
        return points
    }

    @Test(arguments: [180, 360, 517, 640, 1_000])
    func fullPassUsesProjectedPastAndFutureUntilTheFirstMapEdges(width: Int) throws {
        let view = try #require(Projection(mercatorCenter: map.center, size: size, span: Double(width)))
        let motion = TrafficLabels.Motion(start: view.origin, end: view.origin, duration: 0)
        let track = SatelliteTrack(satellite: satellite, map: view, endDate: date, motion: motion)
        let route = points(on: track.path)
        let exit = try #require(route.first)
        let entry = try #require(route.last)
        #expect(view.bounds.insetBy(dx: -0.001, dy: -0.001).contains(track.path.boundingBoxOfPath))
        #expect(!view.bounds.insetBy(dx: 0.001, dy: 0.001).contains(entry))
        #expect(!view.bounds.insetBy(dx: 0.001, dy: 0.001).contains(exit))
        let split = try #require(route.firstIndex(of: view.origin))
        for seconds in [-5.0, 5.0] {
            let projected = view.project(try #require(satellite.position(at: date.addingTimeInterval(seconds))))
            let index = try #require(route.firstIndex { hypot($0.x - projected.x, $0.y - projected.y) < 0.001 })
            #expect(seconds < 0 ? index > split : index < split)
        }
        #expect(track.startFraction == track.endFraction)
        #expect(track.duration == 0)
    }

    private func equatorial(node: Double) throws -> Satellite {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: node, perigee: 0, anomaly: 0, bStar: 0))
        return Satellite(id: "1", label: "EQUATORIAL", epoch: date, orbit: orbit)
    }

    @Test func dateLinePassRemainsContinuousAndNameClearsHorizontalTrack() throws {
        let initial = try equatorial(node: 0)
        let longitude = try #require(initial.position(at: date)).longitude
        let object = try equatorial(node: (179.99 - longitude + 360).truncatingRemainder(dividingBy: 360))
        let center = try #require(object.position(at: date))
        let view = try #require(Projection(mercatorCenter: center, size: size, span: 640))
        let motion = TrafficLabels.Motion(start: view.origin, end: view.origin, duration: 0)
        let track = SatelliteTrack(satellite: object, map: view, endDate: date, motion: motion)
        let route = points(on: track.path)
        #expect(center.longitude > 179.9)
        #expect(try #require(object.position(at: date.addingTimeInterval(5))).longitude < -179)
        #expect(abs(track.path.boundingBoxOfPath.width - size.width) < 0.001)
        #expect(zip(route, route.dropFirst()).allSatisfy { a, b in (0...20).contains(a.x - b.x) })
        let layout = HoverLayout(bounds: view.bounds, cities: [], targets: [])
        let placement = layout.placement(for: CGSize(width: 120, height: 20), at: view.origin,
                                         movingTo: view.origin, avoiding: track.path)
        #expect(abs(placement.offset.y) >= 20)
    }

    // Cover passes that end at the map edge and passes that expire inside it.
    @Test(arguments: [false, true], [0.0, Satellite.maximumAge - 12])
    func dashesStayInPlaceUntilTheSatellitePasses(lightExplore: Bool, age: TimeInterval) throws {
        let object = try equatorial(node: 0)
        let start = date.addingTimeInterval(age)
        let center = try #require(object.position(at: start))
        let view = try #require(Projection(mercatorCenter: center, size: size, span: 640))
        let parent = CALayer()
        parent.bounds = view.bounds
        let layer = SatelliteTrackLayer(parent: parent, scale: 2, color: 0x69f3ea, lightExplore: lightExplore)

        // Read a fixed strip of the map just east of the initial position.
        func coverage(after seconds: Double) throws -> [Bool] {
            let instant = start.addingTimeInterval(seconds)
            let point = view.project(try #require(object.position(at: instant)))
            let motion = TrafficLabels.Motion(start: point, end: point, duration: 0)
            layer.update(SatelliteTrack(satellite: object, map: view, endDate: instant, motion: motion), at: 0)
            let image = try #require(Canvas.image(size: CGSize(width: 128, height: 4), scale: 2) { context in
                context.translateBy(x: -view.origin.x, y: 2 - view.origin.y)
                layer.group.render(in: context)
            })
            let bytes = try #require(image.dataProvider?.data as Data?)
            let row = (image.height / 2) * image.bytesPerRow
            return (0..<image.width).map { bytes[row + 4 * $0 + 3] > 128 }
        }

        let initial = try coverage(after: 0)
        let later = try coverage(after: 3.25)
        // The satellite covers about 42 points. Gaps behind it fill in,
        // while every dash and gap beyond 50 points stays put.
        #expect(initial[4..<72].contains(false))
        #expect(later[4..<72].allSatisfy { $0 })
        let ahead = initial[100...]
        #expect(ahead.contains(true))
        // A gap in the rendered prediction still belongs to the hover area.
        let gap = try #require(ahead.firstIndex(of: false))
        let x = view.origin.x + (CGFloat(gap) + 0.5) / 2
        let area = try #require(layer.hitArea)
        #expect(area.contains(CGPoint(x: x, y: view.origin.y + 5)))
        #expect(area.contains(CGPoint(x: x, y: view.origin.y + 7)) == false)
        let changed = zip(ahead, later[100...]).filter(!=).count
        #expect(changed == 0)
    }

    @Test(arguments: [false, true])
    func disablingHoverRemovesTheSubscribedTrackAcrossUpdates(animated: Bool) throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let saved = try #require(TrafficSubscription(kind: .satellite, value: satellite.label))
        func samples(_ seconds: Double) -> [Marker] {
            Marker.samples(at: date.addingTimeInterval(seconds), map: map, flights: [], satellites: [satellite],
                           animated: animated, subscriptions: [saved])
        }
        let t = CACurrentMediaTime()
        let initial = samples(0)
        let marker = try #require(initial.first)
        traffic.update(initial, labels: true, fadeChanges: animated, at: t)
        let root = try #require(parent.sublayers?.first)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(marker.point, at: t + 0.1)
        traffic.updateHover(marker.point, at: t + 0.5)
        let track = try #require(root.sublayers?.first)
        let past = try #require(track.sublayers?.first as? CAShapeLayer)
        let split = past.strokeStart
        traffic.update(samples(1), labels: true, fadeChanges: animated, at: t + 1)
        #expect(root.sublayers?.first === track)
        #expect(past.strokeStart < split)
        if animated {
            #expect(past.animation(forKey: "strokeStart")?.beginTime == t + 1)
        }
        for second in [2.0, 3.0] {
            traffic.update(samples(second), labels: false, fadeChanges: animated, at: t + second)
            #expect(traffic.hasHoverTargets == false)
            #expect(track.superlayer == nil)
            #expect(root.sublayers?.count == 1)
            let caption = try #require(root.sublayers?.first?.sublayers?.first { $0.name == "SkyAbove.subscriptionCaption" })
            #expect(caption.opacity == 1)
        }
    }

    @Test func subscriptionChangesDoNotInterruptTrackFadesOrHover() throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let plain = try sample()
        var saved = plain
        saved.subscriptionLabel = saved.label
        let t = CACurrentMediaTime()
        traffic.update([plain], labels: true, at: t)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(plain.point, at: t + 0.1)
        traffic.updateHover(plain.point, at: t + 0.5)
        let track = try #require(parent.sublayers?.first?.sublayers?.first)
        traffic.updateHover(.zero, at: t + 1)
        traffic.updateHover(.zero, at: t + 2)
        try #require(track.opacity == 0)
        traffic.update([saved], labels: true, at: t + 2.1)
        #expect(track.opacity == 0)
        #expect(track.animation(forKey: "opacity")?.beginTime == t + 2)
        traffic.updateHover(.zero, at: t + 2.3)
        #expect(track.superlayer == nil)
        traffic.updateHover(plain.point, at: t + 3)
        traffic.updateHover(plain.point, at: t + 3.4)
        let next = try #require(parent.sublayers?.first?.sublayers?.first)
        try #require(next.name == "SkyAbove.satelliteTrack")
        traffic.update([plain], labels: true, at: t + 4)
        #expect(next.superlayer != nil)
        traffic.updateHover(nil, at: t + 4.1)
        #expect(next.superlayer == nil)
    }

    @Test(arguments: [0.0, 5.0])
    func unsubscribedPassRequiresConfirmedHoverAndFadesWithTheLabel(returnOffset: TimeInterval) throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let marker = try sample()
        let t = CACurrentMediaTime()
        traffic.update([marker], labels: true, at: t)
        let root = try #require(parent.sublayers?.first)
        let iconGroup = try #require(root.sublayers?.first)
        let label = try #require(iconGroup.sublayers?.last)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(marker.point, at: t + 1)
        traffic.updateHover(marker.point, at: t + 1.29)
        #expect(root.sublayers?.count == 1)
        traffic.updateHover(marker.point, at: t + 1.31)
        let track = try #require(root.sublayers?.first)
        let past = try #require(track.sublayers?.first as? CAShapeLayer)
        let future = try #require(track.sublayers?.last as? CAShapeLayer)
        #expect(track.zPosition < iconGroup.zPosition)
        #expect(past.lineDashPattern == nil)
        #expect(future.lineDashPattern?.isEmpty == false)
        #expect(past.strokeColor == Palette.pacific.satellite.ink(0.9))
        #expect(past.strokeColor == future.strokeColor)
        #expect(past.path == future.path)
        #expect(past.strokeStart == future.strokeEnd)
        #expect((0.01...0.99).contains(future.strokeEnd))
        #expect(future.strokeStart == 0 && past.strokeEnd == 1)
        let enter = try #require(track.animation(forKey: "opacity"))
        #expect(enter.beginTime == label.animation(forKey: "opacity")?.beginTime)
        #expect(enter.duration == 0.2)
        traffic.updateHover(.zero, at: t + 2)
        traffic.updateHover(.zero, at: t + 2.99)
        #expect(track.opacity == 1 && label.opacity == 1)
        traffic.updateHover(.zero, at: t + 3)
        #expect(track.opacity == 0 && label.opacity == 0)
        let leave = try #require(track.animation(forKey: "opacity"))
        #expect(leave.beginTime == t + 3)
        #expect(leave.beginTime == label.animation(forKey: "opacity")?.beginTime)
        traffic.updateHover(try sample(at: returnOffset).point, at: t + 3.1)
        let reversal = try #require(track.animation(forKey: "opacity") as? CABasicAnimation)
        let alpha = try #require(reversal.fromValue as? Float)
        #expect(abs(alpha - 0.5) < 0.001)
        let overlay = try #require(label.superlayer)
        #expect(root.sublayers == [track, iconGroup, overlay])
        #expect(overlay.zPosition > iconGroup.zPosition)
        traffic.updateHover(.zero, at: t + 4)
        traffic.updateHover(.zero, at: t + 5)
        traffic.updateHover(.zero, at: t + 5.21)
        #expect(track.superlayer == nil)
        #expect(overlay.superlayer == nil)
        #expect(label.isHidden)
        #expect(root.sublayers?.count == 1)
    }

    @Test(arguments: [false, true])
    func onlyAnOpenTrackKeepsHoverOnBothSidesOfTheIcon(animated: Bool) throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let marker = try sample()
        let past = try sample(at: -5).point
        let future = try sample(at: 5).point
        let t = CACurrentMediaTime()
        traffic.update([marker], labels: true, fadeChanges: animated, at: t)
        let root = try #require(parent.sublayers?.first)
        let name = try #require(root.sublayers?.first?.sublayers?.last)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(future, at: t + 0.1)
        traffic.updateHover(future, at: t + 0.5)
        #expect(name.isHidden)
        traffic.updateHover(marker.point, at: t + 0.6)
        traffic.updateHover(marker.point, at: t + 0.95)
        let track = try #require(root.sublayers?.first)
        try #require(track.sublayers?.first is CAShapeLayer)

        traffic.updateHover(past, at: t + 1)
        traffic.updateHover(past, at: t + 2.5)
        #expect(track.superlayer === root && track.opacity == 1)
        #expect(name.isHidden == false && name.opacity == 1)
        traffic.updateHover(marker.point, at: t + 3)
        traffic.updateHover(.zero, at: t + 3.1)
        traffic.updateHover(future, at: t + 3.9)
        traffic.updateHover(future, at: t + 5.5)
        #expect(track.superlayer === root && track.opacity == 1)
        #expect(name.isHidden == false && name.opacity == 1)

        let deadline = traffic.updateHover(.zero, at: t + 6)
        #expect(deadline == 1)
        traffic.updateHover(.zero, at: t + 7)
        traffic.updateHover(.zero, at: t + 7.21)
        #expect(track.superlayer == nil)
        #expect(name.isHidden)
        traffic.updateHover(past, at: t + 8)
        traffic.updateHover(past, at: t + 8.5)
        #expect(name.isHidden)
    }

    @Test func stationaryPointerKeepsTheTrackAcrossReportsAndCrossingTraffic() throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let marker = try sample()
        let point = marker.point
        let center = map.coordinate(at: point)
        let plane = try #require(Marker(id: "A", label: "A", kind: .aircraft,
                                        current: center, previous: center, map: map))
        let t = CACurrentMediaTime()
        traffic.update([marker], labels: true, at: t)
        let root = try #require(parent.sublayers?.first)
        let name = try #require(root.sublayers?.first?.sublayers?.last)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(point, at: t + 0.1)
        traffic.updateHover(point, at: t + 0.5)
        let track = try #require(root.sublayers?.first)
        try #require(track.sublayers?.first is CAShapeLayer)

        for second in 1...5 {
            let time = Double(second)
            let moving = try sample(at: time - 1, animated: true)
            traffic.update([moving, plane], labels: true, at: t + time)
            traffic.updateHover(point, at: t + time + 0.9)
        }
        #expect(track.superlayer === root && track.opacity == 1)
        #expect(name.isHidden == false && name.opacity == 1)
        traffic.updateHover(point, at: t + 6) { false }
        #expect(track.superlayer == nil)
        #expect(name.isHidden)
    }

    @Test(arguments: [false, true], [false, true])
    func leavingTheMapRemovesThePathDuringTheHold(animated: Bool, crossingEdge: Bool) throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let marker = try sample()
        let t = CACurrentMediaTime()
        traffic.update([marker], labels: true, fadeChanges: animated, at: t)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(marker.point, at: t + 0.1)
        traffic.updateHover(marker.point, at: t + 0.5)
        traffic.updateHover(.zero, at: t + 0.8)
        let root = try #require(parent.sublayers?.first)
        let track = try #require(root.sublayers?.first)
        #expect(track.sublayers?.first is CAShapeLayer)
        let departing = marker.transformed(by: .init(translationX: 0, y: map.bounds.height / 2 + 2))
        traffic.update(crossingEdge ? [departing] : [], labels: true, fadeChanges: animated, at: t + 1)
        #expect(track.superlayer == nil)
        #expect(traffic.hasHoverTargets == false)
        if crossingEdge {
            #expect(root.sublayers?.count == 1)
            #expect(root.sublayers?.first?.opacity == 1)
        }
    }

    @Test(arguments: [false, true])
    func splitFollowsInterpolatedIconEvenWhenHoverStartsBetweenReports(lightExplore: Bool) throws {
        let parent = CALayer()
        parent.bounds = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific, lightExplore: lightExplore)
        let t = CACurrentMediaTime()
        let initial = try sample()
        let next = try sample(animated: true)
        traffic.update([initial], labels: true, at: t - 1)
        traffic.update([next], labels: true, at: t)
        let root = try #require(parent.sublayers?.first)
        let icon = try #require(root.sublayers?.first)
        let movement = try #require(icon.animation(forKey: "position"))
        let position = TrafficLabels.Motion(start: initial.point, end: next.point, duration: 1)
        traffic.updateHover(.zero, at: t)
        traffic.updateHover(position.point(after: 0.1), at: t + 0.1)
        traffic.updateHover(position.point(after: 0.45), at: t + 0.45)
        let track = try #require(root.sublayers?.first)
        let strokes = try #require(track.sublayers as? [CAShapeLayer])
        try #require(strokes.count == (lightExplore ? 4 : 2))
        let past = strokes[strokes.count - 2]
        let future = strokes[strokes.count - 1]
        let expectedColor = lightExplore ? 0x345e9d : 0x69f3ea
        #expect(past.strokeColor == expectedColor.ink(0.9))
        #expect(future.strokeColor == past.strokeColor)
        #expect(past.lineWidth == 1.5 && future.lineWidth == 1.5)
        #expect(past.lineDashPattern == nil)
        #expect(future.lineDashPattern == [6, 5])
        if lightExplore {
            let weight = CGFloat(0.30).squareRoot()
            for (edge, main) in [(strokes[0], past), (strokes[1], future)] {
                #expect(edge.strokeColor == 0x000000.ink(0.9 * weight))
                #expect(abs(edge.lineWidth - (1.5 + 1.05 * weight)) < 0.001)
                #expect(edge.lineDashPattern == main.lineDashPattern)
                #expect(edge.path == main.path)
                #expect(edge.strokeStart == main.strokeStart)
                #expect(edge.strokeEnd == main.strokeEnd)
            }
        }
        let path = try #require(past.path)
        let route = points(on: path)
        var length = 0.0
        var distances = [0.0]
        for (a, b) in zip(route, route.dropFirst()) {
            length += hypot(b.x - a.x, b.y - a.y)
            distances.append(length)
        }
        let start = try #require(route.firstIndex(of: initial.point))
        let end = try #require(route.firstIndex(of: next.point))
        #expect(end == start - 1)
        for layer in strokes {
            let key = layer.lineDashPattern == nil ? "strokeStart" : "strokeEnd"
            let animation = try #require(layer.animation(forKey: key) as? CABasicAnimation)
            #expect(animation.beginTime == movement.beginTime)
            #expect(animation.duration == movement.duration)
            let from = try #require(animation.fromValue as? CGFloat)
            let to = try #require(animation.toValue as? CGFloat)
            #expect(abs(from * length - distances[start]) < 0.001)
            #expect(abs(to * length - distances[end]) < 0.001)
        }
        traffic.updateHover(.zero, at: t + 0.6)
        traffic.update([try sample(at: 1, animated: true)], labels: true, at: t + 1)
        for layer in strokes {
            let key = layer.lineDashPattern == nil ? "strokeStart" : "strokeEnd"
            #expect(layer.animation(forKey: key)?.beginTime == t + 1)
        }
        #expect(track.opacity == 1)
        traffic.update([next], labels: false, at: t + 1.1)
        #expect(track.superlayer == nil)
        #expect(root.sublayers?.count == 1)
    }
}
