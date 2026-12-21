import AppKit
import Observation
import os
import Testing
@testable import SkyAbove

@MainActor
struct VisibilityTests {
    private let frame = CGRect(x: 0, y: 0, width: 480, height: 320)

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            let signal = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = condition() } onChange: { signal.continuation.finish() }
            for await _ in signal.stream {}
        }
    }

    private func loadedDesktop(center: GeoPoint = .seattle) async throws -> Desktop {
        _ = NSApplication.shared
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let screen = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
        screen.window.alphaValue = 0
        let atlas = try MapData()
        await withCheckedContinuation { ready in
            screen.reload(atlas: atlas, center: center, settings: Preferences(placeNames: false),
                          appearance: MapAppearance(.satellite), allowNetwork: true) { ready.resume() }
        }
        try #require(screen.mapState == .ready)
        return screen
    }

    @Test(.timeLimit(.minutes(1)))
    func transientOcclusionsPreserveBothMovingLayersAndNeverTriggerRestore() async throws {
        let date = Date.now
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let satellite = Satellite(id: "1", label: "Test", epoch: date, orbit: orbit)
        let center = try #require(satellite.position(at: date))
        let flight = Flight(id: "abc", label: "N123", heading: 90, observedAt: date,
                            origin: center, speedKnots: 400)
        let screen = try await loadedDesktop(center: center)
        defer { screen.close() }
        var changes = 0
        screen.visibilityChanged = { changes += 1 }
        let overlay = try #require(screen.window.contentView?.layer?.sublayers?.last)
        let now = CACurrentMediaTime()
        func draw(_ seconds: Double, motion: Bool = true) {
            _ = screen.refresh(at: date.addingTimeInterval(seconds), animated: motion, fadeChanges: motion,
                               flights: [flight], satellites: [satellite], settings: Preferences(),
                               mediaTime: now + seconds)
        }
        draw(0, motion: false)
        draw(1)
        let original = try #require(overlay.sublayers)
        try #require(original.count == 2)
        for _ in 0..<10 {
            screen.checkOcclusion { _ in false }
            screen.checkOcclusion { _ in false }
            #expect(!screen.isCovered)
            screen.checkOcclusion { _ in true }
        }
        #expect(changes == 0)
        #expect(overlay.animation(forKey: "restore") == nil)
        for item in original {
            #expect(item.superlayer === overlay)
            #expect(item.opacity == 1 && item.animation(forKey: "opacity") == nil)
            #expect(item.animation(forKey: "position")?.beginTime == now + 1)
        }

        screen.setCovered(true)
        #expect(original.allSatisfy { $0.superlayer == nil })
        screen.checkOcclusion { _ in true }
        draw(10)
        let fade = try #require(overlay.animation(forKey: "restore") as? CABasicAnimation)
        #expect(fade.duration == 0.2)
        #expect(fade.fromValue as? Float == 0 && fade.toValue as? Float == 1)
        let group = try #require(overlay.sublayers?.last)
        let move = try #require(group.animation(forKey: "position") as? CABasicAnimation)
        let map = try #require(Projection(mercatorCenter: center, size: frame.size, span: Double(Preferences().span)))
        let current = try #require(satellite.position(at: date.addingTimeInterval(10)))
        let next = try #require(satellite.position(at: date.addingTimeInterval(11)))
        #expect(move.fromValue as? CGPoint == map.project(current))
        #expect(move.toValue as? CGPoint == map.project(next))
        #expect(move.beginTime == fade.beginTime)
        draw(10.1)
        #expect(overlay.animation(forKey: "restore")?.beginTime == fade.beginTime)
        screen.setCovered(true)
        #expect(overlay.animation(forKey: "restore") == nil)
        screen.checkOcclusion { _ in true }
        draw(20, motion: false)
        #expect(overlay.animation(forKey: "restore") == nil)
        #expect(overlay.sublayers?.allSatisfy { $0.animation(forKey: "position") == nil } == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func spaceHandoffPreservesBothPositionsAndConvergesToTheLiveOrbit() async throws {
        let date = Date.now
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let satellite = Satellite(id: "1", label: "Test", epoch: date, orbit: orbit)
        let center = try #require(satellite.position(at: date))
        let flight = Flight(id: "abc", label: "N123", heading: 90, observedAt: date,
                            origin: center, speedKnots: 400)
        let desktop = try await loadedDesktop(center: center)
        defer { desktop.close() }
        let layer = try #require(desktop.window.contentView?.layer)
        let overlay = try #require(layer.sublayers?.last)
        let now = CACurrentMediaTime()
        func draw(_ seconds: Double) {
            _ = desktop.refresh(at: date.addingTimeInterval(seconds), animated: seconds > 0, fadeChanges: false,
                                flights: [flight], satellites: [satellite], settings: Preferences(),
                                mediaTime: now + seconds)
        }
        draw(0)
        draw(1)
        var shown = [String: CGPoint]()
        desktop.collectPositions(at: now + 1.5, into: &shown, focusedID: nil, cameraScale: nil)
        try #require(shown.count == 2)
        desktop.updateMotion(.spaces, at: now + 1.5)
        #expect(layer.speed == 0)
        #expect(overlay.convertTime(now + 2.2, from: nil) == now + 1.5)
        desktop.updateMotion(.endSpaces, at: now + 2.5)
        #expect(layer.speed == 1)
        draw(2.5)
        var resumed = [String: CGPoint]()
        desktop.collectPositions(at: now + 2.5, into: &resumed, focusedID: nil, cameraScale: nil)
        #expect(shown == resumed)
        #expect(overlay.animation(forKey: "restore") == nil)
        draw(3.5)
        draw(4.5)
        let map = try #require(desktop.map)
        let live = try #require(satellite.position(at: date.addingTimeInterval(5.5)))
        var caughtUp = [String: CGPoint]()
        desktop.collectPositions(at: now + 5.5, into: &caughtUp, focusedID: nil, cameraScale: nil)
        #expect(caughtUp["s1"] == map.project(live))
        desktop.updateMotion(.overview, at: now + 5.5)
        desktop.updateMotion(nil, at: now + 5.75, reset: true)
        #expect(layer.speed == 1)
        #expect(!desktop.motion.isHeld)
        #expect(desktop.motion.lag(at: now + 5.75) == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func sustainedSwipeProtectsTheLayerFromPendingAndNewCoverChecks() async throws {
        let screen = try await loadedDesktop()
        defer { screen.close() }
        let surface = try #require(screen.window.contentView?.layer)
        let start = CACurrentMediaTime()
        // Occlusion can arrive either side of the first Dock observation.
        screen.checkOcclusion(grace: .zero) { _ in false }
        screen.updateMotion(.spaces, at: start)
        screen.checkOcclusion(grace: .zero) { _ in false }
        for tick in 1...90 {
            screen.updateMotion(.spaces, at: start + Double(tick) / 10)
            await Task.yield()
        }
        #expect(!screen.isCovered)
        #expect(surface.speed == 0)
        #expect(surface.convertTime(start + 9, from: nil) == start)
        let adjustment = screen.updateMotion(.endSpaces, at: start + 9.25)
        #expect(adjustment == 9.25)
        #expect(surface.convertTime(start + 9.25, from: nil) == start)
        #expect(surface.speed == 1)
        // Once the gesture ends an ordinary cover still pauses the screen.
        screen.checkOcclusion { _ in true }
        await withCheckedContinuation { done in
            screen.visibilityChanged = { if screen.isCovered { done.resume() } }
            screen.checkOcclusion(grace: .zero) { _ in false }
        }
        screen.visibilityChanged = nil
        #expect(screen.isCovered)
    }

    @Test(.timeLimit(.minutes(1)))
    func coverDeadlineRechecksVisibilityAndDoesNotRestartOnDuplicateEvents() async throws {
        let screen = try await loadedDesktop()
        defer { screen.close() }
        var changes = [Bool]()
        screen.visibilityChanged = { changes.append(screen.isCovered) }
        // Simulate a reveal whose notification hasn't been delivered yet.
        var checks = 0
        await withCheckedContinuation { finished in
            screen.checkOcclusion(grace: .zero) { _ in
                checks += 1
                guard checks > 1 else { return false }
                finished.resume()
                return true
            }
        }
        #expect(!screen.isCovered)
        #expect(changes.isEmpty)
        // Cancel a pending deadline, then start a new uninterrupted cover.
        screen.checkOcclusion(grace: .zero) { _ in false }
        screen.checkOcclusion { _ in true }
        await withCheckedContinuation { finished in
            screen.checkOcclusion(grace: .zero) { _ in
                checks += 1
                if checks == 4 { finished.resume() }
                return false
            }
            screen.checkOcclusion { _ in false }
        }
        #expect(screen.isCovered)
        screen.checkOcclusion { _ in true }
        screen.checkOcclusion { _ in true }
        #expect(changes == [true, false])
    }

    @Test(.timeLimit(.minutes(1)))
    func coveringTheLastLiveSurfaceCancelsDownloadsAndRevealingResumes() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: true, satellites: false, placeNames: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let screens = (0..<2).map { _ in
            let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
            desktop.window.alphaValue = 0
            return desktop
        }
        enum Event { case started, cancelled }
        let events = AsyncStream<Event>.makeStream()
        defer { events.continuation.finish() }
        let aircraft = FlightService { _ in
            events.continuation.yield(.started)
            do {
                try await Task.sleep(for: .seconds(120))
            } catch {
                events.continuation.yield(.cancelled)
                throw error
            }
            throw URLError(.timedOut)
        }
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft,
                                 makeDesktops: { screens })
        defer { model.stop() }
        screens.forEach { $0.setCovered(true) }
        model.resetScreens()
        model.setOnline(true)
        try await waitUntil { !model.loadingMap }
        var iterator = events.stream.makeAsyncIterator()
        let map = try #require(model.previewMap)
        model.setPanelVisible(true)
        #expect(await iterator.next() == .started)
        screens[1].setCovered(false)
        model.setPanelVisible(false)
        // Only the last screen being covered should end this request.
        screens[1].setCovered(true)
        #expect(await iterator.next() == .cancelled)
        screens[0].setCovered(false)
        #expect(await iterator.next() == .started)
        screens[0].setCovered(true)
        #expect(await iterator.next() == .cancelled)
        #expect(model.previewMap?.id == map.id)
        #expect(model.flightNote == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func coveredScreenClearsAnimationsAndRestoresCachedTrafficSynchronously() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = Preferences(flights: true, satellites: false, placeNames: false)
        settings.subscriptions = [try #require(TrafficSubscription(kind: .flight, value: "N123"))]
        settings.save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let screen = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
        screen.window.alphaValue = 0
        let aircraft = FlightService { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            let json = """
            {"now":\(Date.now.timeIntervalSince1970 * 1000),"ac":[
              {"hex":"abc","flight":"N123","category":"A7","lat":47.6,"lon":-122.3,
               "alt_baro":3000,"gs":35,"track":90,"seen_pos":0}]}
            """
            return (Data(json.utf8), response)
        }
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft,
                                 makeDesktops: { [screen] })
        defer { model.stop() }
        model.resetScreens()
        model.setOnline(true)
        try await waitUntil { model.flightCount == 1 }
        let map = try #require(model.previewMap)
        let surface = try #require(screen.window.contentView?.layer)
        let traffic = try #require(surface.sublayers?.last)
        let halo = try #require(surface.sublayers?.first?.sublayers?.last?.sublayers?.first)
        let animated = model.locationHalo == .pulsing
        #expect(screen.hasHoverTargets)
        #expect(traffic.sublayers?.count == 1)
        for _ in 0..<5 {
            screen.setCovered(true)
            #expect(traffic.sublayers?.isEmpty != false)
            #expect(halo.animationKeys()?.isEmpty != false)
            #expect(halo.opacity == 0)
            #expect(screen.hasHoverTargets == false)
            model.setPanelVisible(true)
            #expect(model.flightCount == 1)
            #expect(traffic.sublayers?.isEmpty != false)
            model.setPanelVisible(false)
            screen.setCovered(false)
            let object = try #require(traffic.sublayers?.first)
            #expect(object.opacity == 1)
            #expect(object.animation(forKey: "opacity") == nil)
            #expect((object.animation(forKey: "position") != nil) == animated)
            #expect((halo.animation(forKey: "pulse") != nil) == animated)
            #expect(screen.hasHoverTargets)
            #expect(model.previewMap?.id == map.id)
        }
        screen.setCovered(true)
        model.setOnline(false)
        screen.setCovered(false)
        #expect(screen.hasHoverTargets == false)
        #expect(model.flightCount == 0)
        #expect(halo.opacity == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func unavailableCatalogAfterUncoveringClearsThePreviousShortlist() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let cache = URL.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: cache)
        }
        let now = Date.now
        let epoch = now.ISO8601Format(.init(includingFractionalSeconds: true)).dropLast()
        let csv = Data("""
        OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT
        ISS,1998-067A,\(epoch),15.499,.0007,51.63,116,137,302,0,U,25544,999,60007,.0001,0,0
        """.utf8)
        try csv.write(to: cache)
        let point = try #require(SatelliteCatalog.decode(csv, at: now).first?.position(at: now))
        Preferences(flights: false, satellites: true, placeNames: false, fixedCenter: point).save(to: defaults)
        let clock = OSAllocatedUnfairLock(initialState: Date.now)
        let orbits = SatelliteService(cacheURL: cache, now: { clock.withLock { $0 } },
                                      download: { throw URLError(.cannotConnectToHost) })
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let screen = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
        screen.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, orbits: orbits, makeDesktops: { [screen] })
        defer { model.stop() }
        model.resetScreens()
        model.setOnline(true)
        try await waitUntil { model.satelliteCount == 1 }
        screen.setCovered(true)
        clock.withLock { $0.addTimeInterval(SatelliteService.interval + 1) }
        try FileManager.default.removeItem(at: cache)
        screen.setCovered(false)
        try await waitUntil { model.satelliteNote != nil }
        #expect(model.satelliteCount == 0)
        #expect(screen.hasHoverTargets == false)
    }
}
