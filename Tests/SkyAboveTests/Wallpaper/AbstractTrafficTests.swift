import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct AbstractTrafficTests {
    private let parent = CALayer()
    private let flight: Marker
    private let satellite: Marker

    init() throws {
        let map = try #require(Projection(mercatorCenter: .seattle, size: CGSize(width: 880, height: 560), span: 300))
        parent.bounds = map.bounds
        let west = map.coordinate(at: CGPoint(x: 230, y: 160))
        let east = map.coordinate(at: CGPoint(x: 610, y: 430))
        flight = try #require(Marker(id: "12", label: "NORTH", kind: .aircraft, current: west,
                                     previous: west.moved(bearing: 220, kilometers: 3), map: map, aircraftShape: .helicopter))
        satellite = try #require(Marker(id: "16", label: "ORBIT", kind: .satellite, current: east,
                                        previous: east.moved(bearing: 40, kilometers: 5), map: map))
    }

    private func layer(_ name: String, in root: CALayer) -> CALayer? {
        if root.name == "SkyAbove." + name { return root }
        for child in root.sublayers ?? [] {
            if let result = layer(name, in: child) { return result }
        }
        return nil
    }

    @Test(arguments: [TrafficLayer.LabelMode.hover, .preview])
    func artworkAnchorsAndHitsMatchTheProjection(mode: TrafficLayer.LabelMode) throws {
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific, labelMode: mode, style: .christmas)
        let markers = traffic.update([flight, satellite], labels: mode == .hover, fadeChanges: false)
        #expect(markers.map(\.id) == [flight.id, satellite.id])
        for (marker, name) in [(flight, "christmasBulb"), (satellite, "christmasStar")] {
            let icon = try #require(layer(name, in: parent))
            #expect(icon.contents != nil)
            let center = CGPoint(x: icon.bounds.midX, y: icon.bounds.midY)
            let projected = parent.convert(center, from: icon)
            #expect(hypot(projected.x - marker.point.x, projected.y - marker.point.y) < 0.001)
            #expect(traffic.nearestID(to: projected, radius: 1) == marker.id)
        }
        if mode == .hover {
            let now = CACurrentMediaTime()
            traffic.updateHover(.zero, at: now - 0.1)
            traffic.updateHover(flight.point, at: now)
            traffic.updateHover(flight.point, at: now + 0.31)
            #expect(traffic.hoverIsActive)
        }
        traffic.update([], labels: false, fadeChanges: false)
        #expect(traffic.trackedIDs.isEmpty)
        #expect(traffic.hasHoverTargets == false)
        #expect(layer("christmasBulb", in: parent) == nil)
        #expect(layer("christmasStar", in: parent) == nil)
    }

    @Test func lightsStayInPhaseAcrossPanelsAndStopForReducedMotion() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific, style: .christmas)
        traffic.update([flight], labels: false, at: 10)
        let effect = try #require(layer("christmasGlow", in: parent))
        let animation = try #require(effect.animation(forKey: "twinkle") as? CAPropertyAnimation)
        #expect(animation.keyPath == "opacity")
        let preview = CALayer()
        preview.bounds = parent.bounds
        let other = TrafficLayer(parent: preview, scale: 2, palette: .pacific, labelMode: .preview, style: .christmas)
        other.update([flight], labels: false, at: 13)
        let joined = try #require(layer("christmasGlow", in: preview)?.animation(forKey: "twinkle"))
        #expect(joined.duration == animation.duration)
        let offset = animation.timeOffset - animation.beginTime
        let drift = (offset - (joined.timeOffset - joined.beginTime)).remainder(dividingBy: animation.duration)
        #expect(abs(drift) < 0.001)
        traffic.update([flight], labels: false, fadeChanges: false, at: 14)
        #expect(effect.animation(forKey: "twinkle") == nil)
        #expect(effect.contents != nil)
        traffic.update([flight], labels: false, at: 15)
        #expect(effect.animation(forKey: "twinkle") != nil)
    }

    private func sparks(in root: CALayer) -> [CALayer] {
        let field = layer("christmasTrails", in: root)
        return (field?.sublayers ?? []).flatMap { $0.sublayers ?? [] }
            .filter { $0.name == "SkyAbove.christmasSpark" }
    }

    @Test func christmasDustSpreadsAndFadesThenStaysStillForReducedMotion() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let map = try #require(Projection(mercatorCenter: .seattle, size: parent.bounds.size, span: 300))
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific, style: .christmas, span: 300)
        let star = try #require(Marker(id: "16", label: "ORBIT", kind: .satellite, current: map.center,
                                       previous: map.center.moved(bearing: 270, kilometers: 70), map: map,
                                       duration: 1, predicted: map.center.moved(bearing: 90, kilometers: 7)))
        traffic.update([star], labels: false, at: 10)
        let spark = try #require(sparks(in: parent).first)
        let fade = try #require(spark.animation(forKey: "opacity") as? CAKeyframeAnimation)
        let spread = try #require(spark.animation(forKey: "transform.scale") as? CAKeyframeAnimation)
        #expect(fade.beginTime == spread.beginTime)
        #expect(fade.duration == spread.duration)
        let levels = try #require(fade.values as? [Double])
        #expect(levels.contains { $0 > 0.5 })
        #expect(levels.last == 0)
        let sizes = try #require(spread.values as? [Double])
        let startScale = try #require(sizes.first)
        let endScale = try #require(sizes.last)
        #expect(endScale > startScale)

        traffic.update([star], labels: false, fadeChanges: false, at: 11)
        let still = sparks(in: parent)
        #expect(still.contains { $0.contents != nil && $0.opacity > 0.1 })
        #expect(still.allSatisfy { $0.animationKeys()?.isEmpty != false })
        traffic.update([star], labels: false, fadeChanges: false, at: 14.3)
        let redrawn = sparks(in: parent)
        #expect(redrawn.map(\.position) == still.map(\.position))
        #expect(redrawn.map(\.opacity) == still.map(\.opacity))
    }

    @Test(arguments: [90.0, 270.0])
    func christmasKeepsTheSameBulbAndShortensTheTrailBehindAStarAtWiderRanges(previousBearing: Double) throws {
        // The same 70 km of east-west travel projects to fewer points at a wider range.
        let center = GeoPoint(latitude: 0, longitude: 0)
        let previous = center.moved(bearing: previousBearing, kilometers: 70)
        let aircraft = center.moved(bearing: 0, kilometers: 20)
        func render(span: Double, scale: Double, palette: Palette) throws -> (bulb: CALayer, length: CGFloat) {
            let map = try #require(Projection(mercatorCenter: center, size: parent.bounds.size, span: span))
            let root = CALayer()
            root.bounds = map.bounds
            let traffic = TrafficLayer(parent: root, scale: scale, palette: palette, style: .christmas, span: span)
            let star = try #require(Marker(id: "16", label: "ORBIT", kind: .satellite,
                                           current: center, previous: previous, map: map))
            let plane = try #require(Marker(id: "12", label: "NORTH", kind: .aircraft,
                                            current: aircraft, previous: center, map: map))
            traffic.update([plane, star], labels: false, fadeChanges: false, at: 10)
            let bulb = try #require(layer("christmasBulb", in: root))
            let points = sparks(in: root).filter { $0.opacity > 0 }.map(\.position)
            try #require(points.count > 1)
            let back = map.project(previous).x - star.point.x
            #expect(points.allSatisfy { ($0.x - star.point.x) * back > 0 })
            #expect(points.allSatisfy { abs($0.y - star.point.y) < 0.001 })
            let length = try #require(points.map { abs($0.x - star.point.x) }.max())
            return (bulb, length)
        }
        let near = try render(span: 180, scale: 2, palette: .pacific)
        let wide = try render(span: 1_000, scale: 1, palette: .twilight)
        #expect(near.bulb.contents != nil)
        #expect(near.bulb.contents as AnyObject === wide.bulb.contents as AnyObject)
        #expect(near.bulb.affineTransform() == wide.bulb.affineTransform())
        #expect(wide.length < near.length)
    }

    @Test func watchedStarsUseARingWithoutCaptionsOrMapSymbols() {
        var watched = satellite
        watched.subscriptionLabel = "ORBIT"
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific, style: .christmas)
        traffic.update([watched], labels: true, fadeChanges: false)
        #expect(layer("watchRing", in: parent) != nil)
        #expect(layer("subscriptionCaption", in: parent) == nil)
        #expect(layer("subscriptionDisc", in: parent) == nil)
        traffic.update([watched], labels: false, focusedID: watched.id)
        #expect(layer("watchRing", in: parent) == nil)
        #expect(layer("followRing", in: parent) == nil)
        #expect(layer("followHalo", in: parent) == nil)
        traffic.update([satellite], labels: false)
        #expect(layer("watchRing", in: parent) == nil)
        #expect(layer("followRing", in: parent) == nil)
    }

    @Test(arguments: [TrafficLayer.LabelMode.hover, .preview], [true, false])
    func christmasHidesOnlyTheFollowedRing(mode: TrafficLayer.LabelMode, animated: Bool) throws {
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific, labelMode: mode, style: .christmas)
        var plane = flight
        var orbit = satellite
        plane.subscriptionLabel = plane.label
        orbit.subscriptionLabel = orbit.label
        for (focused, other) in [(plane, orbit), (orbit, plane)] {
            traffic.update([plane, orbit], labels: false, fadeChanges: animated, focusedID: focused.id)
            #expect(layer("followRing", in: parent) == nil)
            #expect(layer("followHalo", in: parent) == nil)
            let ring = try #require(layer("watchRing", in: parent))
            #expect(ring.superlayer?.position == other.point)
            #expect(traffic.nearestID(to: focused.point, radius: 1) == focused.id)
            traffic.update([focused], labels: false, fadeChanges: false, focusedID: focused.id)
            #expect(layer("watchRing", in: parent) == nil)
            #expect(layer("followRing", in: parent) == nil)
            traffic.update([focused], labels: false, fadeChanges: false)
            #expect(layer("watchRing", in: parent) != nil)
        }
    }
}
