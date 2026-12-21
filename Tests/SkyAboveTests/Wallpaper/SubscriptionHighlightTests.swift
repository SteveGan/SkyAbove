import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct SubscriptionHighlightTests {
    private let date = Date(timeIntervalSince1970: 1_797_502_052)
    private let map: Projection
    private let parent = CALayer()
    private let traffic: TrafficLayer
    private let subscription: TrafficSubscription

    init() throws {
        map = try #require(Projection(mercatorCenter: .seattle, size: CGSize(width: 720, height: 480), span: 640))
        subscription = try #require(TrafficSubscription(kind: .flight, value: "UAL123"))
        parent.frame = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
    }

    private func aircraft(_ index: Int, callSign: String, x: CGFloat, y: CGFloat = 100) -> Flight {
        Flight(id: String(index), label: callSign, heading: 90, observedAt: date,
               origin: map.coordinate(at: CGPoint(x: x, y: y)), speedKnots: 480, typeCode: "B738")
    }

    private func samples(_ flights: [Flight], after seconds: Double = 0) -> [Marker] {
        Marker.samples(at: date.addingTimeInterval(seconds), map: map, flights: flights, satellites: [],
                       subscriptions: [subscription])
    }

    private func satelliteFixture() throws -> (Satellite, Projection) {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15.499, eccentricity: 0.0007, inclination: 51.63,
                                                node: 116, perigee: 137, anomaly: 302, bStar: 0.0001))
        let satellite = Satellite(id: "99993", label: "STARLINK-3219", epoch: date, orbit: orbit)
        let center = try #require(satellite.position(at: date))
        let screen = try #require(Projection(mercatorCenter: center, size: map.bounds.size, span: 640))
        return (satellite, screen)
    }

    private func captions() -> [CALayer] {
        let groups = parent.sublayers?.first?.sublayers ?? []
        return groups.flatMap { $0.sublayers ?? [] }.filter { $0.name == "SkyAbove.subscriptionCaption" }
    }

    private func beacon(in group: CALayer) throws -> (halo: CALayer, disc: CALayer) {
        let halo = try #require(group.sublayers?.first { $0.name == "SkyAbove.subscriptionHalo" })
        let disc = try #require(group.sublayers?.first { $0.name == "SkyAbove.subscriptionDisc" })
        return (halo, disc)
    }

    private func expectSuppressed(_ caption: CALayer, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(caption.opacity == 0, sourceLocation: sourceLocation)
        #expect(caption.animation(forKey: "opacity") == nil, sourceLocation: sourceLocation)
    }

    @Test func oneFlightCanChangeAircraftAndOneAircraftCanChangeItsCallSign() throws {
        let original = aircraft(1, callSign: "UAL0123", x: 100)
        let other = aircraft(1, callSign: "UAL1234", x: 100)
        let replacement = aircraft(2, callSign: "UAL123", x: 200)
        let marker = try #require(samples([original]).first)
        #expect(marker.subscriptionLabel == "UAL123")
        #expect(marker.hoverLabel.hasPrefix("UAL0123"))
        traffic.update([marker], labels: false, fadeChanges: false)
        let oldCaption = try #require(captions().first)
        traffic.update(samples([other, replacement]), labels: false, fadeChanges: false)
        #expect(oldCaption.superlayer == nil)
        let caption = try #require(captions().first)
        #expect(captions().count == 1)
        #expect(caption.superlayer?.position == samples([replacement]).first?.point)
        #expect(samples([replacement], after: Flight.lifetime + 1).isEmpty)
    }

    @Test(arguments: [("AS123", "ASA123"), ("ASA123", "AS123")])
    func exactCallSignsDoNotTranslateBetweenAirlineCodes(_ saved: String, _ other: String) throws {
        let flights = [aircraft(1, callSign: saved, x: 100), aircraft(2, callSign: other, x: 250)]
        let rule = try #require(TrafficSubscription(kind: .flight, value: saved))
        let markers = Marker.samples(at: date, map: map, flights: flights, satellites: [], subscriptions: [rule])
        #expect(markers.map(\.subscriptionLabel) == [saved, nil])
    }

    @Test func missingCallSignCannotMatchAnAircraftAddress() throws {
        let data = Data("""
        {"now":\(date.timeIntervalSince1970 * 1000),"ac":[
        {"hex":"aa0123","lat":47.61,"lon":-122.33,"alt_baro":30000,"gs":455,"track":90,"seen_pos":0}]}
        """.utf8)
        let flights = try JSONDecoder().decode(FlightFeed.self, from: data).flights(receivedAt: date)
        let exact = try #require(TrafficSubscription(kind: .flight, value: "AA0123"))
        let pattern = try #require(TrafficSubscription(kind: .flight, value: #"^aa\d+$"#, isRegex: true))
        let sample = try #require(Marker.samples(at: date, map: map, flights: flights, satellites: [],
                                                subscriptions: [exact, pattern]).first)
        #expect(sample.label == "AA0123")
        #expect(sample.subscriptionLabel == nil)
    }

    @Test(arguments: [true, false])
    func flightRegexUsesTheTransmittedCallSignAndYieldsToAnExactCallSign(exactFirst: Bool) throws {
        let flights = [aircraft(1, callSign: "UAL0123", x: 100), aircraft(2, callSign: "UAL0124", x: 250),
                       aircraft(3, callSign: "UAL124", x: 400), aircraft(4, callSign: "ANA0124", x: 550)]
        let rule = try #require(TrafficSubscription(kind: .flight, value: #"al01\d"#, isRegex: true))
        let unrelated = try #require(TrafficSubscription(kind: .satellite, value: "^ANA", isRegex: true))
        let rules = exactFirst ? [subscription, rule, unrelated] : [unrelated, rule, subscription]
        let markers = Marker.samples(at: date, map: map, flights: flights, satellites: [], subscriptions: rules)
        #expect(markers.map(\.subscriptionLabel) == ["UAL123", "UAL0124", nil, nil])
        traffic.update(markers, labels: false, fadeChanges: false)
        #expect(captions().count == 2)

        let remaining = Marker.samples(at: date, map: map, flights: flights, satellites: [], subscriptions: [rule])
        #expect(remaining.map(\.subscriptionLabel) == ["UAL0123", "UAL0124", nil, nil])
        traffic.update(remaining, labels: false, fadeChanges: false)
        #expect(captions().count == 2)
    }

    @Test(arguments: [true, false])
    func everyFlightIsDrawnAndTheSubscriptionCaptionStaysInsideTheMap(hover: Bool) throws {
        var flights = (0..<60).map { aircraft($0, callSign: "TEST\($0)", x: CGFloat(50 + $0 * 9)) }
        flights.append(aircraft(100, callSign: "UAL123", x: 719, y: 478))
        let markers = samples(flights)
        let last = try #require(markers.last)
        traffic.update(markers, labels: hover, fadeChanges: false)
        let root = try #require(parent.sublayers?.first)
        #expect(root.sublayers?.count == flights.count)
        #expect(traffic.trackedIDs == Set(markers.map(\.id)))
        let caption = try #require(captions().first)
        let group = try #require(caption.superlayer)
        #expect(group.position == last.point)
        #expect(caption.opacity == 1)
        #expect(caption.contents != nil)
        #expect(map.bounds.contains(caption.frame.offsetBy(dx: last.point.x, dy: last.point.y)))
        #expect(traffic.hasHoverTargets == hover)
        traffic.update(samples(flights.indices.map { aircraft($0, callSign: "UAL123", x: 200) }),
                       labels: hover, fadeChanges: false)
        #expect(captions().count == flights.count)
    }

    @Test func denseMixedTrafficKeepsEveryOrdinaryAndSubscribedIconOnDesktopAndPreview() throws {
        let (first, screen) = try satelliteFixture()
        // Both the ordinary and subscribed groups exceed the former 180-icon ceiling.
        let count = 192
        let flights = (0..<count).map { index in
            Flight(id: String(index), label: index.isMultiple(of: 2) ? "UAL123" : "DAL456", heading: 90,
                   observedAt: date, origin: screen.coordinate(at: .init(x: 200, y: 100)), speedKnots: 480)
        }
        let satellites = (0..<count).map { index in
            Satellite(id: String(90_000 + index), label: index.isMultiple(of: 2) ? "STARLINK-\(index)" : "SKYLARK",
                      epoch: date, orbit: first.orbit)
        }
        let rule = try #require(TrafficSubscription(kind: .satellite, value: #"^starlink-\d+$"#, isRegex: true))
        let markers = Marker.samples(at: date, map: screen, flights: flights, satellites: satellites,
                                     subscriptions: [subscription, rule])
        let ids = Set(markers.map(\.id))
        try #require(ids.count == 2 * count)
        for kind in [Marker.Kind.aircraft, .satellite] {
            let objects = markers.filter { $0.kind == kind }
            #expect(objects.count == count)
            #expect(objects.compactMap(\.subscriptionLabel).count == count / 2)
        }
        let preview = CALayer()
        preview.frame = screen.bounds
        let overlay = TrafficLayer(parent: preview, scale: 2, palette: .pacific, labelMode: .preview)
        for (renderer, surface) in [(traffic, parent), (overlay, preview)] {
            renderer.update(markers, labels: false, fadeChanges: false)
            #expect(renderer.trackedIDs == ids)
            let groups = try #require(surface.sublayers?.first?.sublayers)
            #expect(groups.contains { $0.name == "SkyAbove.satelliteTrack" } == false)
            #expect(groups.count == 2 * count)
            let parts = groups.flatMap { $0.sublayers ?? [] }
            #expect(parts.count { $0.name == "SkyAbove.subscriptionDisc" } == count)
        }
        #expect(captions().count == count)
    }

    @Test func subscribedFlightClipsAtTheEdgeButFadesOnReportLoss() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let flight = aircraft(1, callSign: "UAL123", x: 719.9)
        let small = try #require(Projection(mercatorCenter: .seattle, size: map.bounds.size, span: 180))
        #expect(Marker.samples(at: date, map: small, flights: [flight], satellites: [],
                              subscriptions: [subscription]).isEmpty)
        traffic.update(samples([flight]), labels: false, at: 1)
        let caption = try #require(captions().first)
        let group = try #require(caption.superlayer)
        let entry = try #require(group.animation(forKey: "opacity"))
        #expect(samples([flight], after: 1).isEmpty)
        let crossing = Marker.samples(at: date.addingTimeInterval(1), map: map, flights: [flight], satellites: [],
                                      subscriptions: [subscription], continuing: traffic.trackedIDs)
        let edge = try #require(crossing.first)
        #expect(traffic.update(crossing, labels: false, at: 2).isEmpty)
        #expect(group.position.x > map.bounds.maxX)
        #expect(group.opacity == 1)
        #expect(group.animation(forKey: "opacity")?.beginTime == entry.beginTime)
        #expect(caption.isHidden == false)
        let haloOnly = edge.transformed(by: .init(translationX: 24, y: 0))
        traffic.update([haloOnly], labels: false, at: 3)
        #expect(group.superlayer != nil)
        #expect(caption.isHidden)
        traffic.update(samples([flight]), labels: false, at: 4)
        #expect(caption.isHidden == false)
        traffic.update([], labels: false, at: 5)
        #expect(group.opacity == 0)
        #expect(group.animation(forKey: "opacity") != nil)
        #expect(caption.superlayer === group)
        traffic.update(samples([flight]), labels: false, at: 5.1)
        #expect(captions() == [caption])
        #expect(group.opacity == 1)
        traffic.update([], labels: false, fadeChanges: false, at: 5.2)
        #expect(group.superlayer == nil)
    }

    @Test func twoSubscriptionsAvoidEachOtherAndThePreviewKeepsEveryIcon() throws {
        let second = try #require(TrafficSubscription(kind: .flight, value: "DAL456"))
        let flights = [aircraft(1, callSign: "UAL123", x: 300), aircraft(2, callSign: "DAL456", x: 302)]
        let markers = Marker.samples(at: date, map: map, flights: flights, satellites: [],
                                     subscriptions: [subscription, second])
        traffic.update(markers, labels: false, fadeChanges: false)
        let frames = try captions().map { caption in
            let center = try #require(caption.superlayer?.position)
            return caption.frame.offsetBy(dx: center.x, dy: center.y)
        }
        try #require(frames.count == 2)
        #expect(frames[0].intersects(frames[1]) == false)

        let preview = CALayer()
        preview.frame = map.bounds
        let overlay = TrafficLayer(parent: preview, scale: 2, palette: .pacific, labelMode: .preview)
        let crowd = samples((10..<70).map { aircraft($0, callSign: "TEST\($0)", x: CGFloat($0 * 3), y: 400) })
        let scaled = markers.map { $0.transformed(by: .init(scaleX: 0.5, y: 0.5)) }
        overlay.update(crowd + scaled, labels: false, fadeChanges: false)
        let groups = try #require(preview.sublayers?.first?.sublayers)
        #expect(groups.count == crowd.count + scaled.count)
        for marker in scaled {
            #expect(groups.contains { $0.position == marker.point })
        }
        let parts = groups.flatMap { $0.sublayers ?? [] }
        #expect(parts.contains { $0.name == "SkyAbove.subscriptionCaption" } == false)
        #expect(overlay.hasHoverTargets == false)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite], [false, true])
    func subscribingAddsAMatchingCaptionAndUnsubscribingRestoresTheOriginalIcon(kind: Marker.Kind, light: Bool) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific, lightExplore: light)
        let name = kind == .aircraft ? "UA123" : "STARLINK-1"
        let plain = try #require(Marker(id: "1", label: name, kind: kind, current: .seattle, previous: .seattle, map: map))
        traffic.update([plain], labels: false, fadeChanges: false)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let original = try #require(group.sublayers)
        let heading = try #require(original.first)
        let icon = try #require(heading.sublayers?.first)
        let symbol = try #require(icon.contents as AnyObject?)
        let size = icon.bounds
        var subscribed = plain
        subscribed.subscriptionLabel = name
        traffic.update([subscribed], labels: false, fadeChanges: false)
        let (halo, disc) = try beacon(in: group)
        let caption = try #require(group.sublayers?.last)
        #expect(group.sublayers == [halo, disc] + original + [caption])
        #expect(heading.sublayers == [icon])
        let glyph = try #require(icon.contents as AnyObject?)
        #expect(glyph !== symbol)
        #expect(icon.bounds == size)
        #expect(icon.affineTransform().isIdentity)
        #expect(caption.name == "SkyAbove.subscriptionCaption")
        #expect(caption.backgroundColor == disc.backgroundColor)
        #expect(caption.cornerRadius == 5)
        #expect(caption.borderWidth == 0)
        let colors = Palette.pacific.trafficColors(lightExplore: light)
        let color = kind == .aircraft ? colors.flight : colors.satellite
        #expect(disc.backgroundColor == color.ink())
        let displayed = try #require(Canvas.image(size: caption.bounds.size, scale: 2) { caption.render(in: $0) })
        let pixels = try #require(displayed.dataProvider?.data as Data?)
        func opaquePixels(matching rgb: Int) -> Int {
            let channels = [rgb >> 16, (rgb >> 8) & 255, rgb & 255]
            return stride(from: 0, to: pixels.count, by: 4).count { i in
                pixels[i + 3] == 255 && channels.indices.allSatisfy { abs(Int(pixels[i + $0]) - channels[$0]) <= 5 }
            }
        }
        #expect(opaquePixels(matching: color) > displayed.width * displayed.height / 2)
        let ink = light && kind == .satellite ? 0xffffff : 0x101d29
        #expect(opaquePixels(matching: ink) > 12)
        traffic.update([plain], labels: false, fadeChanges: false)
        #expect(group.sublayers == original)
        #expect(icon.contents as AnyObject? === symbol)
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite], [false, true])
    func previewBeaconMatchesTheTargetAndKeepsPulsingWhileMoving(kind: Marker.Kind, light: Bool) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let overlay = TrafficLayer(parent: parent, scale: 2, palette: .twilight, lightExplore: light, labelMode: .preview)
        let colors = Palette.twilight.trafficColors(lightExplore: light)
        let color = kind == .aircraft ? colors.flight : colors.satellite
        var marker = try #require(Marker(id: "1", label: "Test", kind: kind, current: .seattle, previous: .seattle,
                                         map: map, duration: 1))
        marker.subscriptionLabel = marker.label
        overlay.update([marker], labels: false, at: 12)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let (halo, disc) = try beacon(in: group)
        #expect(disc.position == .zero)
        #expect(disc.bounds.size == CGSize(width: 30, height: 30))
        #expect(disc.cornerRadius == 15)
        #expect(disc.borderWidth == 2)
        #expect(disc.borderColor == 0xe5e5ea.ink())
        #expect(disc.backgroundColor == color.ink())
        #expect(disc.animationKeys()?.isEmpty != false)
        #expect(halo.position == .zero)
        #expect(halo.backgroundColor == color.ink())
        #expect(halo.bounds.size == CGSize(width: 66, height: 66))
        #expect(halo.cornerRadius == 33)
        #expect(halo.opacity == 0)
        let pulse = try #require(halo.animation(forKey: "pulse") as? CAAnimationGroup)
        #expect(pulse.duration == 2.5)
        #expect(pulse.repeatCount == .infinity)
        let animations = try #require(pulse.animations as? [CABasicAnimation])
        let expand = try #require(animations.first { $0.keyPath == "transform" })
        let fade = try #require(animations.first { $0.keyPath == "opacity" })
        let start = try #require((expand.fromValue as? NSValue)?.caTransform3DValue)
        let end = try #require((expand.toValue as? NSValue)?.caTransform3DValue)
        #expect(CATransform3DIsAffine(start))
        #expect(start.m11 == 15.0 / 33.0 && start.m22 == start.m11)
        #expect(CATransform3DIsIdentity(end))
        #expect((fade.fromValue as? NSNumber)?.floatValue == 0.42)
        #expect((fade.toValue as? NSNumber)?.floatValue == 0)

        let moved = marker.transformed(by: .init(translationX: 20, y: -4))
        overlay.update([moved], labels: false, at: 13)
        #expect(group.position == moved.correctedDestination(from: marker.point))
        #expect(group.animation(forKey: "position") != nil)
        #expect(disc.superlayer === group)
        #expect(halo.superlayer === group)
        #expect(halo.animation(forKey: "pulse")?.beginTime == pulse.beginTime)
    }

    @Test func motionChangesOnlyAffectTheHaloAndKeepTheDiscAndCaption() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let markers = samples([aircraft(1, callSign: "UAL123", x: 300)])
        traffic.update(markers, labels: false, at: 10)
        let caption = try #require(captions().first)
        let group = try #require(caption.superlayer)
        let (halo, disc) = try beacon(in: group)
        #expect(halo.animation(forKey: "pulse") != nil)
        traffic.update(markers, labels: false, fadeChanges: false, at: 11)
        #expect(halo.animationKeys()?.isEmpty != false)
        #expect(halo.opacity == 0.22)
        #expect(halo.cornerRadius == 23)
        #expect(disc.superlayer === group)
        #expect(disc.opacity == 1)
        traffic.update(markers, labels: true, at: 12)
        #expect(halo.animation(forKey: "pulse") != nil)
        #expect(halo.cornerRadius == 33)
        #expect(captions() == [caption])
        var plain = try #require(markers.first)
        plain.subscriptionLabel = nil
        traffic.update([plain], labels: true, at: 13)
        #expect(halo.superlayer == nil)
        #expect(disc.superlayer == nil)
        #expect(captions().isEmpty)
    }

    @Test(arguments: Marker.Icon.allCases, [false, true])
    func beaconSymbolsContrastWithTheirDiscs(symbol: Marker.Icon, light: Bool) throws {
        let shape: AircraftShape = switch symbol {
        case .lightPlane: .small
        case .helicopter: .helicopter
        default: .unknown
        }
        let id = symbol == .iss ? Satellite.issID : "1"
        let name = symbol == .starlink ? "STARLINK-1" : "Test"
        var marker = try #require(Marker(id: id, label: name, kind: symbol.kind, current: .seattle, previous: .seattle,
                                         map: map, aircraftShape: shape))
        try #require(marker.icon == symbol)
        marker.subscriptionLabel = name
        let parent = CALayer()
        parent.frame = map.bounds
        let overlay = TrafficLayer(parent: parent, scale: 2, palette: .pacific, lightExplore: light)
        overlay.update([marker], labels: false)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let icon = try #require(group.sublayers?.compactMap { $0.sublayers?.first }.first)
        let image = try #require(Canvas.image(size: icon.bounds.size, scale: 2) { icon.render(in: $0) })
        let pixels = try #require(image.dataProvider?.data as Data?)
        let white = light && symbol.kind == .satellite
        let ink = stride(from: 0, to: pixels.count, by: 4).count { i in
            guard pixels[i + 3] > 240 else { return false }
            let rgb = pixels[i..<(i + 3)]
            return white ? rgb.allSatisfy { $0 > 220 } : rgb.allSatisfy { $0 < 60 }
        }
        #expect(ink > 20)
        if symbol == .helicopter {
            let rotor = try #require(icon.sublayers?.first)
            #expect(rotor.animation(forKey: "transform.rotation.z") != nil)
            marker.subscriptionLabel = nil
            overlay.update([marker], labels: false)
            let ordinary = try #require(icon.sublayers?.first)
            #expect(ordinary.contents as AnyObject? !== rotor.contents as AnyObject?)
            #expect(ordinary.animation(forKey: "transform.rotation.z") != nil)
        }
    }

    @Test func subscribingDuringHoverAndTurningHoverOffKeepsTheCaption() throws {
        let flight = aircraft(1, callSign: "UAL123", x: 240)
        let plain = try #require(Marker.samples(at: date, map: map, flights: [flight], satellites: []).first)
        traffic.update([plain], labels: true, at: 1)
        traffic.updateHover(.zero, at: 1.1)
        traffic.updateHover(plain.point, at: 1.2)
        traffic.updateHover(plain.point, at: 1.55)
        traffic.update(samples([flight]), labels: true, at: 2)
        let caption = try #require(captions().first)
        expectSuppressed(caption)
        traffic.update(samples([flight]), labels: false, at: 2.1)
        #expect(caption.opacity == 1)
        #expect(caption.animation(forKey: "opacity") == nil)
        #expect(traffic.hasHoverTargets == false)
        traffic.update([plain], labels: false, at: 2.2)
        #expect(caption.superlayer == nil)
    }

    @Test(arguments: [true, false])
    func hoverKeepsTheCaptionHiddenUntilTheFlightCardIsGone(animated: Bool) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let marker = try #require(samples([aircraft(1, callSign: "UAL123", x: 300)]).first)
        traffic.update([marker], labels: true, fadeChanges: animated, at: 1)
        let caption = try #require(captions().first)
        let group = try #require(caption.superlayer)
        traffic.updateHover(.zero, at: 1.1)
        traffic.updateHover(marker.point, at: 1.2)
        traffic.updateHover(marker.point, at: 1.55)
        expectSuppressed(caption)
        let overlay = try #require(parent.sublayers?.first?.sublayers?.last)
        #expect(overlay.zPosition > group.zPosition)
        let card = try #require(overlay.sublayers?.first)
        #expect(card.bounds.height == 40)
        #expect(card.contents != nil)
        traffic.updateHover(.zero, at: 1.9)
        if animated {
            #expect(card.animation(forKey: "opacity") != nil)
            expectSuppressed(caption)
            traffic.updateHover(marker.point, at: 2.0)
            #expect(card.opacity == 1)
            expectSuppressed(caption)
            traffic.updateHover(.zero, at: 2.4)
            traffic.updateHover(.zero, at: 2.59)
            #expect(card.isHidden == false)
            expectSuppressed(caption)
            traffic.updateHover(.zero, at: 2.61)
        }
        #expect(overlay.superlayer == nil)
        #expect(caption.opacity == 1)
        #expect(caption.superlayer === group)
        traffic.update([marker], labels: false, fadeChanges: false, at: 3)
        #expect(captions() == [caption])
        #expect(traffic.hasHoverTargets == false)
    }

    @Test func satellitePatternsMatchOnlyDisplayedNamesAndLabelEachObjectOnce() throws {
        let (first, screen) = try satelliteFixture()
        let satellites = [first,
                          Satellite(id: "99994", label: "STARLINK-3220", epoch: date, orbit: first.orbit),
                          Satellite(id: "99995", label: "SKYLARK 1", epoch: date, orbit: first.orbit),
                          Satellite(id: "99996", label: "SKYLARK 2", epoch: date, orbit: first.orbit)]
        let name = try #require(TrafficSubscription(kind: .satellite, value: #"link-\d"#, isRegex: true))
        let exact = try #require(TrafficSubscription(kind: .satellite, value: first.label))
        let number = try #require(TrafficSubscription(kind: .satellite, value: #"^9999[45]$"#, isRegex: true))
        let unrelated = try #require(TrafficSubscription(kind: .flight, value: "^SKY", isRegex: true))
        let markers = Marker.samples(at: date, map: screen, flights: [], satellites: satellites,
                                     subscriptions: [name, exact, number, unrelated])
        #expect(markers.map(\.subscriptionLabel) == ["STARLINK-3219", "STARLINK-3220", nil, nil])
        traffic.update(markers, labels: true, fadeChanges: false)
        #expect(captions().count == 2)
        let groups = try #require(parent.sublayers?.first?.sublayers)
        #expect(groups.contains { $0.name == "SkyAbove.satelliteTrack" } == false)
    }

    @Test(arguments: [true, false], [true, false])
    func subscribedSatelliteShowsItsTrackOnlyOnConfirmedHover(regex: Bool, animated: Bool) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let (satellite, screen) = try satelliteFixture()
        let query = regex ? #"^starlink-\d+$"# : "starlink-3219"
        let saved = try #require(TrafficSubscription(kind: .satellite, value: query, isRegex: regex))
        let marker = try #require(Marker.samples(at: date, map: screen, flights: [], satellites: [satellite],
                                                subscriptions: [saved]).first)
        #expect(marker.subscriptionLabel == marker.hoverLabel)
        #expect(marker.hoverLabel == satellite.label)
        traffic.update([marker], labels: true, fadeChanges: animated, at: 1)
        let root = try #require(parent.sublayers?.first)
        let caption = try #require(captions().first)
        let icon = try #require(caption.superlayer)
        #expect(root.sublayers == [icon])
        traffic.updateHover(.zero, at: 1.1)
        traffic.updateHover(marker.point, at: 1.2)
        traffic.updateHover(marker.point, at: 1.49)
        #expect(root.sublayers == [icon])
        traffic.updateHover(marker.point, at: 1.55)
        let track = try #require(root.sublayers?.first)
        #expect(track.name == "SkyAbove.satelliteTrack")
        #expect(track.sublayers?.first is CAShapeLayer)
        #expect(root.sublayers?.count == 3)
        let name = try #require(root.sublayers?.last?.sublayers?.first)
        #expect(name.bounds.height == 20)
        #expect(name.contents != nil)
        #expect(name.backgroundColor != caption.backgroundColor)
        if animated {
            #expect(track.animation(forKey: "opacity")?.beginTime == 1.55)
        }
        expectSuppressed(caption)
        traffic.updateHover(.zero, at: 2)
        traffic.updateHover(.zero, at: 2.99)
        #expect(name.opacity == 1 && track.opacity == 1)
        expectSuppressed(caption)
        traffic.updateHover(.zero, at: 3)
        if animated {
            #expect(name.animation(forKey: "opacity") != nil)
            #expect(track.opacity == 0)
            #expect(track.animation(forKey: "opacity")?.beginTime == 3)
            expectSuppressed(caption)
            traffic.updateHover(.zero, at: 3.21)
        }
        #expect(root.sublayers == [icon])
        #expect(track.superlayer == nil)
        #expect(caption.opacity == 1)
        #expect(caption.superlayer === icon)
    }
}
