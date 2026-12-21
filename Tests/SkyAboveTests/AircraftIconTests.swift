import AppKit
import Testing
@testable import SkyAbove

struct AircraftIconTests {
    private let map: Projection
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: GeoPoint(latitude: 0, longitude: 0), size: size, span: 640))
    }

    private func sample(_ shape: AircraftShape) throws -> Marker {
        let flight = Flight(id: "1", label: "TEST", heading: 90, observedAt: date,
                            origin: map.center, speedKnots: 120, shape: shape)
        return try #require(Marker.samples(at: date, map: map, flights: [flight], satellites: [],
                                           animated: true).first)
    }

    @Test(arguments: [
        (AircraftShape.large, Marker.Icon.airliner), (.small, .lightPlane),
        (.helicopter, .helicopter), (.unknown, .airliner)
    ])
    func desktopAndPreviewShareTheSilhouette(shape: AircraftShape, icon: Marker.Icon) throws {
        let marker = try sample(shape)
        let preview = marker.transformed(by: CGAffineTransform(scaleX: 0.4, y: 0.4))
        for item in [marker, preview] {
            #expect(item.icon == icon)
            #expect(item.kind == .aircraft)
            #expect(abs(item.rotation + .pi / 2) < 0.0001)
        }
    }

    @Test(arguments: [1.0, 2.0], [false, true])
    func silhouettesHaveDifferentOutlines(scale: Double, lightExplore: Bool) throws {
        let color = Palette.pacific.trafficColors(lightExplore: lightExplore).flight
        let outlines = try [Marker.Icon.airliner, .lightPlane, .helicopter].map { icon in
            let image = try #require(Sprite.icon(icon, color: color, scale: scale, lightExplore: lightExplore))
            let pixels = try #require(image.dataProvider?.data as Data?)
            // Compare opaque areas, ignoring glow and antialiasing around the edges.
            let mask = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] > 224 }
            #expect(mask.contains(true))
            return mask
        }
        #expect(Set(outlines).count == 3)
    }

    @Test @MainActor func newIdentificationUpdatesAnExistingTrackInPlace() throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let start = CACurrentMediaTime()
        traffic.update([try sample(.unknown)], labels: false, at: start)
        let root = try #require(parent.sublayers?.first)
        let track = try #require(root.sublayers?.first)
        let heading = try #require(track.sublayers?.first)
        let icon = try #require(heading.sublayers?.first)
        let airliner = try #require(icon.contents as AnyObject?)
        #expect(heading.sublayers?.count == 1)

        traffic.update([try sample(.small)], labels: false, at: start + 1)
        let lightPlane = try #require(icon.contents as AnyObject?)
        #expect(lightPlane !== airliner)
        #expect(heading.sublayers?.count == 1)
        traffic.update([try sample(.helicopter)], labels: false, at: start + 2)
        let helicopter = try #require(icon.contents as AnyObject?)
        #expect(helicopter !== lightPlane)
        #expect(helicopter !== airliner)
        let rotor = try #require(icon.sublayers?.first)
        #expect(rotor.animation(forKey: "transform.rotation.z") != nil)
        #expect(heading.sublayers?.count == 1)
        #expect(root.sublayers?.count == 1)
        #expect(track.superlayer === root)
        #expect(track.animation(forKey: "position") != nil)

        traffic.update([try sample(.large)], labels: false, at: start + 3)
        #expect(icon.contents as AnyObject? === airliner)
        #expect(rotor.superlayer == nil)
        #expect(icon.sublayers?.isEmpty != false)
        #expect(heading.sublayers?.count == 1)
        #expect(icon.superlayer === heading)
    }

    @Test(arguments: [false, true])
    @MainActor func rotorKeepsSpinningThroughHoverAndHeadingUpdates(lightExplore: Bool) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific, lightExplore: lightExplore)
        let start = CACurrentMediaTime()
        let json = """
        {"now":1700000000000,"ac":[
          {"hex":"1","t":"B407","lat":0,"lon":0,"alt_baro":950,"gs":0,"track":45,"seen_pos":0}
        ]}
        """
        let flights = try JSONDecoder().decode(FlightFeed.self, from: Data(json.utf8)).flights(receivedAt: date)
        let hovering = try #require(Marker.samples(at: date, map: map, flights: flights, satellites: [],
                                                   animated: true).first)
        #expect(hovering.point == hovering.destination)
        #expect(abs(hovering.rotation + .pi / 4) < 0.0001)
        traffic.update([hovering], labels: false, at: start)
        let track = try #require(parent.sublayers?.first?.sublayers?.first)
        let heading = try #require(track.sublayers?.first)
        let body = try #require(heading.sublayers?.first)
        let rotor = try #require(body.sublayers?.first)
        #expect(rotor.contents != nil)
        #expect(rotor.position == CGPoint(x: body.bounds.midX, y: body.bounds.midY + 1.5))
        #expect(track.animation(forKey: "position") == nil)
        let key = "transform.rotation.z"
        #expect(heading.animation(forKey: key) == nil)
        #expect(body.animation(forKey: key) == nil)
        let spin = try #require(rotor.animation(forKey: key) as? CABasicAnimation)
        #expect(spin.keyPath == key)
        #expect(spin.repeatCount.isInfinite)
        #expect(spin.duration > 0)
        let from = try #require(spin.fromValue as? Double)
        let to = try #require(spin.toValue as? Double)
        #expect(abs(to - from) == 2 * Double.pi)

        traffic.update([hovering], labels: false, at: start + 1)
        traffic.update([try sample(.helicopter)], labels: true, at: start + 2)
        #expect(heading.animation(forKey: key) != nil)
        #expect(body.sublayers?.count == 1)
        #expect(rotor.superlayer === body)
        #expect(rotor.animation(forKey: key)?.beginTime == spin.beginTime)
    }

    @Test @MainActor func disablingMotionKeepsTheRotorVisibleAndAllowsRestart() throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let start = CACurrentMediaTime()
        let marker = try sample(.helicopter)
        traffic.update([marker], labels: false, fadeChanges: false, at: start)
        let track = try #require(parent.sublayers?.first?.sublayers?.first)
        let body = try #require(track.sublayers?.first?.sublayers?.first)
        let rotor = try #require(body.sublayers?.first)
        for (step, enabled) in [false, true, false, true].enumerated() {
            traffic.update([marker], labels: false, fadeChanges: enabled, at: start + Double(step))
            #expect(rotor.superlayer === body)
            #expect(rotor.contents != nil)
            #expect(rotor.isHidden == false)
            #expect((rotor.animation(forKey: "transform.rotation.z") != nil) == enabled)
        }
    }

    @Test(arguments: [AircraftShape.large, .small, .helicopter, .unknown])
    @MainActor func hoveringAircraftRevealsOnlyTheCard(shape: AircraftShape) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
        let marker = try sample(shape)
        let start = CACurrentMediaTime()
        traffic.update([marker], labels: true, at: start)
        let root = try #require(parent.sublayers?.first)
        let track = try #require(root.sublayers?.first)
        let heading = try #require(track.sublayers?.first)
        let card = try #require(track.sublayers?.last)
        #expect(card.isHidden)

        traffic.updateHover(.zero, at: start)
        traffic.updateHover(marker.point, at: start + 0.1)
        traffic.updateHover(marker.point, at: start + 0.5)
        #expect(card.isHidden == false)
        #expect(card.contents != nil)
        let overlay = try #require(card.superlayer)
        #expect(root.sublayers == [track, overlay])
        #expect(track.sublayers == [heading])
        #expect(overlay.sublayers == [card])
        #expect(heading.sublayers?.count == 1)
        #expect(heading.sublayers?.first?.contents != nil)
    }
}
