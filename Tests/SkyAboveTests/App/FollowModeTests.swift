import AppKit
import CoreLocation
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct FollowModeTests {
    private let frame = CGRect(x: 0, y: 0, width: 640, height: 400)

    @MainActor private final class Samples {
        var now = Date.now
        var maps = [Projection]()
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        while !ready() {
            try Task.checkCancellation()
            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = ready() } onChange: { signal.finish() }
            for await _ in changes {}
        }
    }

    private func withFlights(displays: Int = 1, manager: TestLocationManager = TestLocationManager(),
                             lookup: (@Sendable (URL) async -> String)? = nil,
                             onLoad: @escaping @MainActor (Int) async -> Void = { _ in },
                             _ test: @MainActor (AppModel, [Desktop], Samples, UserDefaults) async throws -> Void) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(satellites: false, placeNames: false, hasChosenLocation: true).save(to: defaults)
        let samples = Samples()
        let date = samples.now
        let feed = FlightService { request in
            let url = try #require(request.url)
            let http = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            if url.path.contains("/v2/") {
                let response = try #require(lookup)
                let rows = await response(url)
                let json = #"{"now":\#(date.timeIntervalSince1970 * 1000),"ac":[\#(rows)]}"#
                return (Data(json.utf8), http)
            }
            let json = """
            {"now":\(date.timeIntervalSince1970 * 1000),"ac":[
             {"hex":"aaa","flight":"UAL1","lat":47.61,"lon":-122.15,"alt_baro":13000,"gs":420,"track":90,"seen_pos":0},
             {"hex":"bbb","flight":"UAL1","lat":47.54,"lon":-122.45,"alt_baro":25000,"gs":400,"track":0,"seen_pos":0},
             {"hex":"ccc","flight":"UAL2","lat":41.00,"lon":-122.45,"alt_baro":25000,"gs":400,"track":0,"seen_pos":0}
            ]}
            """
            return (Data(json.utf8), http)
        }
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let screens = (0..<displays).map { index in
            let rect = frame.offsetBy(dx: CGFloat(index) * frame.width, dy: 0)
            let desktop = Desktop(frame: rect, scale: 1, imagery: AppleImagery { map, _, _ in
                samples.maps.append(map)
                await onLoad(samples.maps.count)
                return image
            })
            desktop.window.alphaValue = 0
            return desktop
        }
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: feed,
                                 location: LocationSource(manager: manager),
                                 makeDesktops: { screens }, sampleDate: { samples.now })
        defer { model.stop() }
        model.resetScreens()
        model.setPanelVisible(true)
        model.setOnline(true)
        try await waitUntil { !model.loadingMap && model.followChoices.count == 2 }
        try await test(model, screens, samples, defaults)
    }

    @Test(.timeLimit(.minutes(1)))
    func watchlistPatternCanPickAnUnrenderedFlightAndRespectsLayerAndExpiry() async throws {
        try await withFlights(displays: 2) { model, screens, samples, _ in
            var rule = try #require(TrafficSubscription(kind: .flight, value: "^UAL2$", isRegex: true))
            rule.isHidden = true
            model.settings.watchlistEnabled = false
            let matches = try await model.watchlistMatches(rule)
            let outside = try #require(matches.first)
            #expect(matches.count == 1)
            #expect(model.followChoices.contains(outside.target) == false)
            #expect(model.followSearch.cachedFlights("ual2").map(\.id) == [outside.id])
            try model.followCandidate(outside)
            try await waitUntil { !model.loadingMap && model.followChoices.contains(outside.target) }
            #expect(model.followTarget?.rawID == "ccc")
            let reported = GeoPoint(latitude: 41, longitude: -122.45)
            #expect(model.center.distance(to: reported) < 0.001)
            model.selectedDisplayID = screens[1].display.id
            #expect(model.followTarget == nil)
            #expect(model.center == .seattle)
            model.settings.flights = false
            #expect(throws: FollowSearch.Failure.flightsOff) { try model.followCandidate(outside) }
            model.settings.flights = true
            samples.now.addTimeInterval(61)
            #expect(throws: FollowSearch.Failure.expired) { try model.followCandidate(outside) }
            #expect(model.center == .seattle)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func worldwideSelectionSurvivesAnEmptyRegionAndReacquiresOnlyTheSameAddress() async throws {
        let (recovery, requested) = AsyncStream<Void>.makeStream()
        let (waiting, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        try await withFlights(lookup: { url in
            if url.path == "/api/v2/callsign/UAL123" {
                return """
                {"hex":"a00123","flight":"UAL123","lat":40,"lon":-73,"alt_baro":36000,"gs":420,"track":90,"seen_pos":2},
                {"hex":"b00123","flight":"UAL123","lat":50,"lon":1,"alt_baro":33000,"gs":420,"track":90,"seen_pos":2}
                """
            }
            #expect(url.path == "/api/v2/hex/B00123")
            requested.finish()
            for await _ in waiting {}
            return """
            {"hex":"a00123","flight":"UAL123","lat":40,"lon":-73,"alt_baro":36000,"gs":420,"track":90,"seen_pos":0},
            {"hex":"b00123","flight":"NEW1","lat":50,"lon":1.01,"alt_baro":33000,"gs":420,"track":90,"seen_pos":0}
            """
        }) { model, _, _, _ in
            let lookup = try #require(FlightLookup("UAL123", kind: .callsign))
            let matches = try await model.followSearch.worldwide(lookup)
            #expect(matches.map(\.target.rawID) == ["a00123", "b00123"])
            let rule = try #require(TrafficSubscription(kind: .flight, value: "UAL123"))
            #expect(try await model.watchlistMatches(rule).map(\.id) == matches.map(\.id))
            #expect(model.center == .seattle)
            let second = try #require(matches.last)
            try model.followCandidate(second)
            #expect(model.followLost == false)
            #expect(abs(model.center.latitude - 50) < 0.01)
            for await _ in recovery {}
            #expect(model.followLost == false)
            #expect(model.followChoices.contains(second.target))
            release.finish()
            try await waitUntil { model.followChoices.contains { $0.label == "NEW1" } }
            #expect(model.followTarget?.rawID == "b00123")
            #expect(model.followLost == false)
            model.stopFollow()
            #expect(model.center == .seattle)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [1, 2])
    func followingCancelsOnlyThisDisplaysPendingLocation(displays: Int) async throws {
        let manager = TestLocationManager()
        try await withFlights(displays: displays, manager: manager) { model, screens, _, _ in
            for screen in screens {
                model.selectedDisplayID = screen.display.id
                #expect(model.mapCenterMode == .fixed)
                model.startFollowing()
                #expect(model.mapCenterMode == .current)
                try #require(model.waitingForLocation)
            }
            #expect(manager.requests == 1)
            let target = try #require(model.followChoices.first)
            model.follow(target)
            try #require(model.mapCenterMode == .follow)
            #expect(model.waitingForLocation == false)
            #expect(manager.stops == (displays == 1 ? 1 : 0))

            // A late callback can still serve another display sharing this manager.
            let fix = CLLocation(latitude: 47.66, longitude: -122.28)
            manager.delegate?.locationManager?(CLLocationManager(), didUpdateLocations: [fix])
            #expect(model.followTarget == target)
            #expect(model.settings.automatic == false)
            model.stopFollow()
            #expect(model.mapCenterMode == .fixed)
            #expect(model.center == .seattle)
            if displays == 2 {
                model.selectedDisplayID = screens[0].display.id
                #expect(model.mapCenterMode == .current)
                #expect(model.hasLocationFix)
                #expect(model.center == GeoPoint(latitude: 47.66, longitude: -122.28))
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func locationPausesOnlyWhileAllRequestingDisplaysFollowTargets() async throws {
        let manager = TestLocationManager()
        manager.location = CLLocation(latitude: GeoPoint.seattle.latitude, longitude: GeoPoint.seattle.longitude)
        try await withFlights(displays: 2, manager: manager) { model, screens, _, _ in
            for screen in screens {
                model.selectedDisplayID = screen.display.id
                model.startFollowing()
                try #require(model.hasLocationFix)
            }
            model.follow(try #require(model.followChoices.first))
            #expect(model.mapCenterMode == .follow)
            #expect(model.hasLocationFix == false)
            #expect(manager.stops == 0)
            model.selectedDisplayID = screens[0].display.id
            #expect(model.mapCenterMode == .current)
            model.follow(try #require(model.followChoices.first))
            #expect(manager.stops == 1)
            #expect(model.settings.automatic)
            model.startFollowing()
            #expect(manager.requests == 2)
            #expect(model.mapCenterMode == .current)
            #expect(model.hasLocationFix)
            model.selectedDisplayID = screens[1].display.id
            #expect(model.mapCenterMode == .follow)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func choosingFixedAfterFollowingDoesNotRestartAutomaticLocation() async throws {
        let manager = TestLocationManager()
        try await withFlights(manager: manager) { model, _, _, _ in
            model.startFollowing()
            model.located(.fix(.seattle))
            try #require(model.settings.automatic)
            #expect(model.mapCenterMode == .current)
            let target = try #require(model.followChoices.first)
            model.follow(target)
            try #require(model.mapCenterMode == .follow)
            #expect(manager.stops == 1)

            model.choose(point: .seattle, name: "Seattle")
            #expect(model.mapCenterMode == .fixed)
            #expect(model.followTarget == nil)
            #expect(model.settings.automatic == false)
            #expect(manager.requests == 1)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func duplicateCallSignsMotionExpiryAndReturn() async throws {
        try await withFlights { model, screens, samples, defaults in
            let desktop = screens[0]
            let original = try #require(model.previewMap)
            let start = samples.now
            #expect(model.followChoices.map(\.id) == ["aaaa", "abbb"])
            let target = try #require(model.followChoices.last)
            model.follow(target)
            try await waitUntil { !model.loadingMap }
            #expect(model.followTarget == target)
            #expect(!model.followLost)
            #expect(model.center.distance(to: GeoPoint(latitude: 47.54, longitude: -122.45)) < 0.001)
            #expect(desktop.map?.center == model.center)
            #expect(desktop.snapshot?.showsCenter == false)
            #expect(model.previewMap?.id == desktop.artwork?.id)
            #expect(model.previewMap?.annotations.isEmpty == true)
            #expect(Preferences.load(from: defaults).fixedCenter == .seattle)
            #expect(samples.maps.count == 2)
            let root = try #require(desktop.window.contentView?.layer)
            let background = try #require(root.sublayers?.first)
            let traffic = try #require(root.sublayers?.last)
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let icon = try #require(traffic.sublayers?.first { $0.position == center })
            let map = try #require(desktop.artwork)
            let firstFrame = background.frame
            // Sample a full minute of flight with a deterministic clock.
            for tick in 1...59 {
                samples.now = start.addingTimeInterval(Double(tick))
                model.motionPreferencesChanged()
                #expect(icon.position == center)
                #expect(icon.animation(forKey: "position") == nil)
                #expect(model.center == desktop.map?.center)
            }
            #expect(model.center.latitude > 47.64)
            #expect(background.frame.minY < firstFrame.minY)
            #expect(samples.maps.count == 2)
            #expect(desktop.artwork?.id == map.id)
            samples.now = start.addingTimeInterval(61)
            model.motionPreferencesChanged()
            let held = model.center
            #expect(model.followLost)
            #expect(model.followChoices.isEmpty)
            #expect(held != .seattle)
            #expect(background.animation(forKey: "follow") == nil)
            samples.now = start.addingTimeInterval(400)
            model.motionPreferencesChanged()
            #expect(model.center == held)
            #expect(desktop.map?.center == held)
            #expect(model.previewMap?.id == map.id)
            model.stopFollow()
            #expect(model.followTarget == nil)
            #expect(!model.followLost)
            #expect(model.center == .seattle)
            #expect(model.previewMap?.id == original.id)
            #expect(desktop.snapshot?.showsCenter == true)
            #expect(samples.maps.count == 2)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func previewTapUsesTheCroppedImageAndRespectsEmptySpace() async throws {
        try await withFlights { model, screens, _, _ in
            let size = CGSize(width: 428, height: 138)
            let rect = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.alphaValue = 0
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            defer { window.close() }
            let preview = PreviewOverlay.Viewport(frame: rect)
            window.contentView = preview
            model.preview = preview
            preview.configure(palette: .pacific, lightExplore: false)
            preview.display(model.previewMap)
            window.orderFrontRegardless()
            preview.layoutSubtreeIfNeeded()
            model.motionPreferencesChanged()
            model.followPreview(at: CGPoint(x: 10, y: 10))
            #expect(model.followTarget == nil)
            let map = try #require(screens[0].map)
            let projected = map.project(GeoPoint(latitude: 47.54, longitude: -122.45))
            let scale = size.width / map.size.width
            let hit = CGPoint(x: rect.midX + (projected.x - map.origin.x) * scale,
                              y: rect.midY - (projected.y - map.origin.y) * scale)
            model.followPreview(at: hit)
            #expect(model.followTarget?.rawID == "bbb")
            try await waitUntil { !model.loadingMap }
            preview.display(model.previewMap, motion: model.previewMotion)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            #expect(preview.markerID(at: center) == "abbb")
            let content = try #require(preview.layer?.sublayers?.first)
            let icons = try #require(content.sublayers?.last?.sublayers)
            let focused = icons.filter { $0.sublayers?.contains { $0.name == "SkyAbove.followHalo" } == true }
            #expect(focused.count == 1)
            let actual = try #require(focused.first?.position)
            #expect(hypot(actual.x - content.bounds.midX, actual.y - content.bounds.midY) < 1e-6)
            model.setPanelVisible(false)
            #expect(preview.markerID(at: center) == nil)
            #expect(model.followTarget?.rawID == "bbb")
            model.settings.wallpaperEnabled = false
            #expect(model.followTarget == nil)
            #expect(model.followChoices.isEmpty)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func christmasReusesTheVisibleLayerWhenSwitchingTargetsMidPan() async throws {
        try await withFlights { model, screens, samples, _ in
            model.settings.mapStyle = .christmas
            try await waitUntil { !model.loadingMap && model.previewMap?.style == .christmas }
            let desktop = screens[0]
            let original = try #require(desktop.map)
            let overlay = try #require(desktop.window.contentView?.layer?.sublayers?.last)
            let first = try #require(model.followChoices.first)
            let second = try #require(model.followChoices.last)
            let start = samples.now
            model.follow(first)
            #expect(desktop.window.contentView?.layer?.sublayers?.last === overlay)
            let next = try #require(desktop.nextMap)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                #expect(model.center.distance(to: original.center) < 0.001)
                #expect(model.center.distance(to: next.center) > 1)
            }
            samples.now = start.addingTimeInterval(0.4)
            model.follow(second)
            #expect(desktop.window.contentView?.layer?.sublayers?.last === overlay)
            #expect(model.followTarget == second)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let interrupted = FollowCamera(center: original.center, next: next.center, date: start)
                #expect(model.center.distance(to: interrupted.stopped(at: samples.now).center) < 0.001)
            }
            let destination = try #require(desktop.nextMap?.center)
            samples.now.addTimeInterval(1)
            model.motionPreferencesChanged()
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                #expect(model.center.distance(to: destination) < 0.001)
            }
            #expect(desktop.window.contentView?.layer?.sublayers?.last === overlay)
            model.stopFollow()
            #expect(model.center == original.center)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func switchingTargetsAndIndependentDisplays() async throws {
        try await withFlights(displays: 2) { model, screens, samples, _ in
            let first = try #require(model.followChoices.first)
            let second = try #require(model.followChoices.last)
            let otherMap = try #require(screens[1].artwork)
            model.follow(first)
            try await waitUntil { !model.loadingMap }
            let firstCenter = model.center
            model.follow(second)
            try await waitUntil { !model.loadingMap }
            #expect(model.followTarget == second)
            #expect(firstCenter.distance(to: model.center) > 10)
            #expect(screens[1].artwork?.id == otherMap.id)
            model.selectedDisplayID = screens[1].display.id
            #expect(model.followTarget == nil)
            #expect(model.center == .seattle)
            model.settings.flights = false
            #expect(model.followChoices.isEmpty)
            samples.now.addTimeInterval(4)
            model.motionPreferencesChanged()
            model.selectedDisplayID = screens[0].display.id
            #expect(model.followTarget == second)
            #expect(!model.followLost)
            model.settings.flights = false
            #expect(model.followLost)
            let held = model.center
            model.located(.fix(GeoPoint(latitude: 47.66, longitude: -122.28)))
            #expect(model.center == held)
            model.choose(point: .seattle, name: "Seattle")
            #expect(model.followTarget == nil)
            #expect(model.center == .seattle)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func spanKeepsTheSelectedDisplayCenteredAndPreservesIndependentState() async throws {
        try await withFlights(displays: 2) { model, screens, samples, _ in
            let target = try #require(model.followChoices.first)
            model.selectedDisplayID = screens[1].display.id
            model.displayMode = .span
            try await waitUntil { !model.loadingMap && model.followChoices.contains(target) }
            model.follow(target)
            try await waitUntil { !model.loadingMap }
            samples.now.addTimeInterval(8)
            model.motionPreferencesChanged()
            let west = try #require(screens[0].map)
            let east = try #require(screens[1].map)
            #expect(model.center == east.center)
            #expect(screens.allSatisfy { $0.mapMotion?.coversView == true })
            let seam = west.coordinate(at: CGPoint(x: frame.width, y: frame.midY))
            #expect(abs(east.project(seam).x) < 1e-6)
            #expect(model.followChoices.count { $0.id == target.id } == 1)
            model.displayMode = .independent
            try await waitUntil { !model.loadingMap }
            #expect(model.followTarget == nil)
            #expect(screens.allSatisfy { $0.map?.center == .seattle })
            model.displayMode = .span
            #expect(model.followTarget == target)
            model.stopFollow()
            #expect(model.center == .seattle)
        }
    }

    @Test func disappearanceFreezesMidMoveAndIgnoresAnotherAircraftWithTheSameName() throws {
        let start = Date.now
        let flight = Flight(id: "001", label: "SKY1", heading: 90, observedAt: start,
                            origin: .seattle, speedKnots: 480)
        let other = Flight(id: "002", label: flight.label, heading: 20, observedAt: start,
                           origin: .seattle, speedKnots: 380)
        let map = try #require(Projection(mercatorCenter: .seattle, size: frame.size, span: 180))
        let marker = try #require(Marker.samples(at: start, map: map, flights: [flight], satellites: []).first)
        let target = FollowTarget(marker)
        let sample = try #require(target.sample(at: start, animated: true, flights: [flight], satellites: []))
        let session = FollowSession(target: target, camera: sample)
        let lostAt = start.addingTimeInterval(0.4)
        session.update(target.sample(at: lostAt, animated: true, flights: [other], satellites: []), at: lostAt)
        let held = session.camera.center
        let expected = try #require(flight.position(at: lostAt))
        #expect(session.lost)
        #expect(held.distance(to: expected) < 0.001)
        #expect(session.camera.next == held)
        let later = start.addingTimeInterval(15)
        session.update(nil, at: later)
        #expect(session.camera.center == held)
        session.update(target.sample(at: later, animated: true, flights: [other, flight], satellites: []), at: later)
        #expect(!session.lost)
        #expect(session.camera.center == flight.position(at: later))
    }

    @Test(.timeLimit(.minutes(1)))
    func interruptingTheFirstBufferThenReconnectingRetriesTheSameCenter() async throws {
        let (waiting, started) = AsyncStream<Void>.makeStream()
        let (pending, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        try await withFlights(onLoad: { count in
            if count == 2 {
                started.finish()
                for await _ in pending {}
            }
        }) { model, screens, samples, _ in
            let target = try #require(model.followChoices.first)
            model.follow(target)
            for await _ in waiting {}
            let selected = model.center
            model.setOnline(false)
            release.finish()
            #expect(model.followLost)
            #expect(model.center == selected)
            #expect(screens[0].mapMotion?.coversView == true)
            #expect(!model.loadingMap)
            model.setOnline(true)
            try await waitUntil { !model.loadingMap && !model.followLost }
            #expect(model.center == selected)
            #expect(screens[0].mapMotion?.coversView == true)
            #expect(samples.maps.count == 3)
            #expect(screens[0].snapshot?.showsCenter == false)
            model.setOnline(false)
            model.stopFollow()
            #expect(screens[0].map?.center == .seattle)
            #expect(screens[0].snapshot?.showsCenter == true)
        }
    }

    private func withFollowedSatellite(
        failingLoad: Int? = nil,
        startOutside: Bool = false,
        _ test: @MainActor (AppModel, Desktop, Samples, Satellite) async throws -> Void
    ) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let cache = URL.temporaryDirectory.appending(path: suite)
        defer {
            try? FileManager.default.removeItem(at: cache)
            defaults.removePersistentDomain(forName: suite)
        }
        let samples = Samples()
        let date = samples.now
        let epoch = date.ISO8601Format(.init(includingFractionalSeconds: true)).dropLast()
        let csv = Data("""
        OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT
        SKYLARK,2026-123A,\(epoch),15.499,.0007,51.63,116,137,302,0,U,99991,999,60007,.0001,0,0
        """.utf8)
        let satellite = try #require(SatelliteCatalog.decode(csv, at: date).first)
        let center = try #require(satellite.position(at: date))
        let home = startOutside ? GeoPoint(latitude: 0, longitude: center.longitude > 0 ? center.longitude - 180
                                                                                      : center.longitude + 180) : center
        let settings = Preferences(span: 180, flights: false, placeNames: false, fixedCenter: home)
        settings.save(to: defaults)
        let orbits = SatelliteService(cacheURL: cache, download: { (csv, 200) })
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { map, _, _ in
            samples.maps.append(map)
            if samples.maps.count == failingLoad { throw URLError(.timedOut) }
            return image
        })
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, orbits: orbits,
                                 makeDesktops: { [desktop] }, sampleDate: { samples.now })
        defer { model.stop() }
        model.resetScreens()
        model.setPanelVisible(true)
        model.setOnline(true)
        if startOutside {
            try await waitUntil { model.previewMap != nil }
            let results = try await model.followSearch.satellites("NORAD 99991")
            let candidate = try #require(results.first)
            let item = try #require(TrafficSubscription(kind: .satellite, value: "SKYLARK"))
            #expect(try await model.watchlistMatches(item).map(\.id) == [candidate.id])
            #expect(model.followChoices.isEmpty)
            #expect(model.center == home)
            try model.followCandidate(candidate)
            #expect(model.followLost == false)
        } else {
            try await waitUntil { !model.followChoices.isEmpty }
            let target = try #require(model.followChoices.first)
            #expect(target.rawID == satellite.id)
            model.follow(target)
        }
        try await waitUntil { !model.loadingMap }
        try await test(model, desktop, samples, satellite)
    }

    @Test(.timeLimit(.minutes(1)))
    func distantCatalogSelectionStartsWithAnEmptyMapAndKeepsTheSavedLocation() async throws {
        try await withFollowedSatellite(startOutside: true) { model, desktop, samples, satellite in
            let home = model.settings.fixedCenter
            #expect(model.followTarget?.rawID == satellite.id)
            #expect(model.center == satellite.position(at: samples.now))
            #expect(desktop.map?.center == model.center)
            #expect(model.followChoices.map(\.rawID) == [satellite.id])
            samples.now.addTimeInterval(2)
            model.motionPreferencesChanged()
            #expect(model.center == satellite.position(at: samples.now))
            model.stopFollow()
            #expect(model.center == home)
            #expect(model.settings.fixedCenter == home)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func wakeAfterLongSleepUsesCurrentSatellitePositionAndReusesValidMaps() async throws {
        try await withFollowedSatellite { model, desktop, samples, satellite in
            let target = try #require(model.followTarget)
            let attempts = samples.maps.count
            model.setPanelVisible(false)
            model.setSleeping(true)
            samples.now.addTimeInterval(110)
            model.desktopDidReturn()
            #expect(samples.maps.count == attempts)
            model.setSleeping(false)
            model.desktopDidReturn()
            try await waitUntil { !model.loadingMap }
            #expect(samples.maps.count == attempts + 1)
            #expect(samples.maps.last?.center == satellite.position(at: samples.now))
            #expect(desktop.mapMotion?.coversView == true)
            #expect(model.followTarget == target)
            model.setSleeping(true)
            model.setSleeping(false)
            try await waitUntil { !model.loadingMap }
            #expect(samples.maps.count == attempts + 1)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func revealingDesktopRetriesFailedMapAtCurrentSatellitePosition() async throws {
        // Load the home map and first follow buffer, then fail the next refresh.
        try await withFollowedSatellite(failingLoad: 3) { model, desktop, samples, satellite in
            let target = try #require(model.followTarget)
            let home = model.settings.fixedCenter
            model.setPanelVisible(false)
            samples.now.addTimeInterval(12)
            model.motionPreferencesChanged()
            try await waitUntil { !model.loadingMap }
            try #require(desktop.mapState == .unavailable)
            let attempts = samples.maps.count

            desktop.setCovered(true)
            samples.now.addTimeInterval(110)
            let current = try #require(satellite.position(at: samples.now))
            desktop.setCovered(false)
            try #require(desktop.mapState == .loading, "Reveal should retry immediately, before the backoff expires.")
            try await waitUntil { !model.loadingMap }
            #expect(samples.maps.count == attempts + 1)
            #expect(samples.maps.last?.center == current)
            #expect(model.followTarget == target)
            #expect(model.followLost == false)
            #expect(model.center == current)
            #expect(desktop.mapMotion?.coversView == true)
            #expect(model.mapError == nil)

            model.stopFollow()
            #expect(model.center == home)
            #expect(desktop.snapshot?.showsCenter == true)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func satelliteFollowsPastTheOriginalRegionAndKeepsItsIconWhenRefreshing() async throws {
        try await withFollowedSatellite { model, desktop, samples, satellite in
            let center = model.settings.fixedCenter
            let date = samples.now
            let surface = try #require(desktop.window.contentView?.layer)
            let icon = try #require(surface.sublayers?.last?.sublayers?.first)
            for second in 1...24 {
                samples.now = date.addingTimeInterval(Double(second))
                model.motionPreferencesChanged()
                try await waitUntil { !model.loadingMap }
                #expect(satellite.position(at: samples.now) == model.center)
                #expect(desktop.map?.center == model.center)
                #expect(desktop.mapMotion?.coversView == true)
                #expect(icon.position == CGPoint(x: frame.midX, y: frame.midY))
                #expect(icon === surface.sublayers?.last?.sublayers?.first)
            }
            #expect(center.distance(to: model.center) > 130)
            #expect((3...8).contains(samples.maps.count))
            let heldMap = try #require(model.previewMap)
            model.setOnline(false)
            let held = model.center
            samples.now.addTimeInterval(110)
            model.motionPreferencesChanged()
            #expect(model.center == held)
            #expect(model.followLost)
            #expect(model.previewMap?.id == heldMap.id)
            // On reconnect the orbit is now far beyond the old regional search.
            let distant = await Tracking.nearby([satellite], regions: [TrackingRegion(center: held, radius: 90)],
                                                     including: [satellite.id], at: samples.now)
            #expect(distant.map(\.id) == [satellite.id])
            model.setOnline(true)
            try await waitUntil { !model.followLost && !model.loadingMap }
            #expect(model.center == satellite.position(at: samples.now))
            model.stopFollow()
            #expect(model.center == center)
        }
    }
}
