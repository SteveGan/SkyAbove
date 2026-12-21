import AppKit
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct SubscriptionIntegrationTests {
    @Test func savedListsKeepTheirOwnOrderAndHiddenRules() throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(wallpaperEnabled: false).save(to: defaults)
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [] })
        let flight = try #require(model.subscription(for: .flight, value: "ASA123"))
        let satellite = try #require(model.subscription(for: .satellite, value: "ASA123"))
        let pattern = try #require(model.subscription(for: .flight, value: "^ASA", isRegex: true))
        model.addSubscription(flight)
        model.addSubscription(satellite)
        model.addSubscription(pattern)
        model.toggleSubscriptionVisibility(flight)

        var hidden = flight
        hidden.isHidden = true
        #expect(model.savedSubscriptions(for: .flight) == [pattern, hidden])
        #expect(model.savedSubscriptions(for: .satellite) == [satellite])
        model.removeSubscription(satellite)
        #expect(model.savedSubscriptions(for: .satellite).isEmpty)
        #expect(model.savedSubscriptions(for: .flight) == [pattern, hidden])
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        while !ready() {
            try Task.checkCancellation()
            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = ready() } onChange: { signal.finish() }
            for await _ in changes {}
        }
    }

    private func layers(named name: String, in parent: CALayer) -> [CALayer] {
        if parent.name == name { return [parent] }
        return (parent.sublayers ?? []).flatMap { layers(named: name, in: $0) }
    }

    @Test(.timeLimit(.minutes(1)))
    func subscriptionsUpdateDesktopAndPreviewUsingExistingReports() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let cache = URL.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: cache)
        }

        // Two nearby satellites share a display name. The third is half an orbit away.
        let now = Date.now
        let epoch = now.ISO8601Format(.init(includingFractionalSeconds: true)).dropLast()
        let csv = Data("""
        OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT
        SKYLARK 3,2026-123A,\(epoch),15.499,.0007,51.63,116,137,302,0,U,99991,999,60007,.0001,0,0
        SKYLARK 7,2026-123B,\(epoch),15.499,.0007,51.63,116,137,122,0,U,99992,999,60007,.0001,0,0
        SKYLARK 3,2026-123C,\(epoch),15.499,.0007,51.63,116,137,302.5,0,U,99993,999,60007,.0001,0,0
        """.utf8)
        let overhead = try #require(SatelliteCatalog.decode(csv, at: now).first)
        let center = try #require(overhead.position(at: now))
        let orbits = SatelliteService(cacheURL: cache, download: { (csv, 200) })
        let settings = Preferences(labels: false, placeNames: false, fixedCenter: center)
        // A legacy entry saved offline has only its number until the catalog arrives.
        let data = try JSONEncoder().encode(settings)
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields.removeValue(forKey: "watchlistEnabled")
        fields["subscriptions"] = [["kind": "satellite", "value": "99991"]]
        defaults.set(try JSONSerialization.data(withJSONObject: fields), forKey: Preferences.key)

        // Keep the original flight request in progress through the first edit.
        let (requests, started) = AsyncStream<URLRequest>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        let visibleFlights = 111...123
        defer {
            started.finish()
            release.finish()
        }
        let aircraft = FlightService { request in
            started.yield(request)
            for await _ in pending {}
            #expect(Task.isCancelled == false)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200,
                                                       httpVersion: nil, headerFields: nil))
            // Keep each report well away from the edge, even as the aircraft move.
            let reports = visibleFlights.map { number in
                let point = center.moved(bearing: Double(number - visibleFlights.lowerBound) * 27, kilometers: 110)
                let callSign = number == 111 ? "" : "ASA\(number) "
                return """
                {"hex":"abc\(number)","flight":"\(callSign)","lat":\(point.latitude),"lon":\(point.longitude),
                 "alt_baro":30000,"gs":360,"track":90,"seen_pos":0}
                """
            }
            let outside = center.moved(bearing: 0, kilometers: 300)
            let json = """
            {"now":\(Date.now.timeIntervalSince1970 * 1_000),"ac":[
              \(reports.joined(separator: ",")),
              {"hex":"abc456","flight":"ASA456","lat":\(outside.latitude),"lon":\(outside.longitude),
               "alt_baro":30000,"gs":360,"track":90,"seen_pos":0}
            ]}
            """
            return (Data(json.utf8), response)
        }
        let frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft, orbits: orbits,
                                 makeDesktops: { [desktop] })
        defer { model.stop() }
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        defer { window.close() }
        let preview = PreviewOverlay.Viewport(frame: frame)
        window.contentView = preview
        model.preview = preview
        preview.configure(palette: settings.palette, lightExplore: false)
        window.orderFrontRegardless()
        preview.layoutSubtreeIfNeeded()

        model.resetScreens()
        try await waitUntil { !model.loadingMap }
        let map = try #require(model.previewMap)
        preview.display(map)
        let desktopTraffic = try #require(desktop.window.contentView?.layer?.sublayers?.last)
        let previewTraffic = try #require(preview.layer?.sublayers?.first?.sublayers?.last)
        func checkTraffic(icons: Int, captions: Int, sourceLocation: SourceLocation = #_sourceLocation) {
            for traffic in [desktopTraffic, previewTraffic] {
                let groups = traffic.sublayers ?? []
                #expect(groups.contains { $0.name == "SkyAbove.satelliteTrack" } == false, sourceLocation: sourceLocation)
                #expect(groups.count == icons, sourceLocation: sourceLocation)
                let discs = layers(named: "SkyAbove.subscriptionDisc", in: traffic)
                let halos = layers(named: "SkyAbove.subscriptionHalo", in: traffic)
                #expect(discs.count == captions, sourceLocation: sourceLocation)
                #expect(halos.count == captions, sourceLocation: sourceLocation)
                for halo in halos {
                    let pulsing = halo.animation(forKey: "pulse") != nil
                    #expect(pulsing == (model.locationHalo == .pulsing), sourceLocation: sourceLocation)
                }
            }
            #expect(layers(named: "SkyAbove.subscriptionCaption", in: previewTraffic).isEmpty, sourceLocation: sourceLocation)
            let names = layers(named: "SkyAbove.subscriptionCaption", in: desktopTraffic)
            #expect(names.count == captions, sourceLocation: sourceLocation)
            for name in names {
                let disc = name.superlayer?.sublayers?.first { $0.name == "SkyAbove.subscriptionDisc" }
                #expect(name.contents != nil, sourceLocation: sourceLocation)
                #expect(name.backgroundColor == disc?.backgroundColor, sourceLocation: sourceLocation)
                #expect(name.cornerRadius == 5, sourceLocation: sourceLocation)
                #expect(name.borderWidth == 0, sourceLocation: sourceLocation)
            }
        }
        model.setOnline(true)
        var iterator = requests.makeAsyncIterator()
        let request = try #require(await iterator.next())
        let radius = try #require(desktop.radius)
        let region = try FlightService.request(center: center, radiusKilometers: radius)
        #expect(request.url == region.url)
        try await waitUntil { model.satelliteCount > 0 }
        try #require(model.satelliteCount == 2)
        let migrated = try #require(model.subscription(for: .satellite, value: "SKYLARK 3"))
        let saved = Preferences.load(from: defaults)
        #expect(saved.watchlistEnabled)
        #expect(saved.pendingSatelliteIDs.isEmpty)
        #expect(saved.subscriptions == [migrated])
        checkTraffic(icons: 2, captions: 2)
        model.removeSubscription(migrated)
        let offscreen = try #require(model.subscription(for: .satellite, value: "skylark 7"))
        #expect(offscreen.matchKey == "SKYLARK 7")
        #expect(model.subscription(for: .satellite, value: "99991") == nil)
        let numeric = try #require(model.subscription(for: .satellite, value: #"^9999\d$"#, isRegex: true))
        model.addSubscription(numeric)
        checkTraffic(icons: 2, captions: 0)
        model.removeSubscription(numeric)

        let sameName = try #require(model.subscription(for: .satellite, value: "SKYLARK   3"))
        let satellite = try #require(model.subscription(for: .satellite, value: "skylark 3"))
        #expect(satellite.matchKey == "SKYLARK 3")
        model.addSubscription(satellite)
        model.addSubscription(sameName)
        #expect(model.settings.subscriptions == [satellite])
        checkTraffic(icons: 2, captions: 2)
        #expect(model.savedSubscription(matching: sameName) == satellite)

        // Overlapping rules still draw one beacon per satellite.
        let byName = try #require(model.subscription(for: .satellite, value: "SKYLARK 3", isRegex: true))
        #expect(model.savedSubscription(matching: byName) == nil)
        model.addSubscription(byName)
        checkTraffic(icons: 2, captions: 2)
        model.toggleSubscriptionVisibility(satellite)
        checkTraffic(icons: 2, captions: 2)
        model.toggleSubscriptionVisibility(byName)
        checkTraffic(icons: 2, captions: 0)
        model.toggleSubscriptionVisibility(byName)
        checkTraffic(icons: 2, captions: 2)
        model.removeSubscription(satellite)
        #expect(model.savedSubscription(matching: sameName) == nil)
        checkTraffic(icons: 2, captions: 2)

        // Save the rule before any aircraft arrive. Only the missing call sign should stay plain.
        let airline = try #require(model.subscription(for: .flight, value: #"^asa\d+$"#, isRegex: true))
        model.addSubscription(airline)
        model.addSubscription(airline)
        release.finish()
        try await waitUntil { model.flightCount > 0 }
        try #require(model.flightCount == visibleFlights.count)
        let iconCount = visibleFlights.count + 2
        checkTraffic(icons: iconCount, captions: iconCount - 1)
        let shortCode = try #require(model.subscription(for: .flight, value: "as 123"))
        model.addSubscription(shortCode)
        let callSign = try #require(model.subscription(for: .flight, value: "ASA0123"))
        #expect(model.savedSubscription(matching: callSign) == nil)
        let flight = try #require(model.subscription(for: .flight, value: "ASA123"))
        model.addSubscription(flight)
        model.addSubscription(callSign)
        #expect(model.savedSubscription(matching: callSign) == flight)
        #expect(model.settings.subscriptions == [flight, shortCode, airline, byName])
        #expect(Preferences.load(from: defaults).subscriptions == [flight, shortCode, airline, byName])
        checkTraffic(icons: iconCount, captions: iconCount - 1)
        #expect(desktop.hasHoverTargets == false)

        // Hiding a rule keeps the traffic icons, other highlights and the saved list order.
        model.toggleSubscriptionVisibility(airline)
        checkTraffic(icons: iconCount, captions: 3)

        // Switching the whole watchlist off keeps ordinary icons and per-entry visibility.
        let entries = model.settings.subscriptions
        model.settings.watchlistEnabled = false
        checkTraffic(icons: iconCount, captions: 0)
        let disabled = Preferences.load(from: defaults)
        #expect(disabled.watchlistEnabled == false)
        #expect(disabled.subscriptions == entries)
        #expect(model.savedSubscription(matching: callSign) == flight)
        model.settings.watchlistEnabled = true
        checkTraffic(icons: iconCount, captions: 3)
        #expect(Preferences.load(from: defaults).watchlistEnabled)
        #expect(model.settings.subscriptions == entries)

        model.toggleSubscriptionVisibility(flight)
        checkTraffic(icons: iconCount, captions: 2)
        model.addSubscription(callSign)
        #expect(model.savedSubscription(matching: callSign)?.isHidden == true)
        let hidden = Preferences.load(from: defaults).subscriptions
        #expect(hidden.map(\.id) == [flight.id, shortCode.id, airline.id, byName.id])
        #expect(hidden.map(\.isHidden) == [true, false, true, false])
        model.toggleSubscriptionVisibility(flight)
        checkTraffic(icons: iconCount, captions: 3)
        model.toggleSubscriptionVisibility(airline)
        checkTraffic(icons: iconCount, captions: iconCount - 1)
        model.removeSubscription(airline)
        #expect(Preferences.load(from: defaults).subscriptions == [flight, shortCode, byName])
        checkTraffic(icons: iconCount, captions: 3)
        model.removeSubscription(byName)
        checkTraffic(icons: iconCount, captions: 1)
        model.removeSubscription(flight)
        #expect(model.settings.subscriptions == [shortCode])
        checkTraffic(icons: iconCount, captions: 0)
        model.addSubscription(flight)
        model.removeSubscription(shortCode)
        checkTraffic(icons: iconCount, captions: 1)
        #expect(model.flightCount == visibleFlights.count)

        model.settings.flights = false
        #expect(model.flightCount == 0)
        #expect(model.satelliteCount == 2)
        #expect(model.savedSubscription(matching: callSign) == flight)
        model.setOnline(false)
        checkTraffic(icons: 0, captions: 0)
        #expect(model.satelliteCount == 0)
        let offline = try #require(model.subscription(for: .satellite, value: #"^skylark \d+$"#, isRegex: true))
        model.addSubscription(offline)
        #expect(Preferences.load(from: defaults).subscriptions == [offline, flight])
        #expect(model.previewMap?.id == map.id)
        started.finish()
        #expect(await iterator.next() == nil)
    }
}
