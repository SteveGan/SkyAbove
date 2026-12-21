import AppKit
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct MapLoadingTests {
    private let frame = CGRect(x: 0, y: 0, width: 400, height: 250)

    private func waitForMap(_ model: AppModel) async {
        while model.loadingMap {
            await withCheckedContinuation { continuation in
                withObservationTracking {
                    _ = model.loadingMap
                } onChange: {
                    continuation.resume()
                }
            }
        }
    }

    private func renderedMap(_ model: AppModel) async throws -> MapArtwork {
        await waitForMap(model)
        return try #require(model.previewMap)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func togglingWallpaperKeepsTheSamePreviewEvenOffline(chosen: Bool) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false, hasChosenLocation: chosen).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var requests = 0
        var screens = [Desktop]()
        let model = try AppModel(atlas: MapData(), defaults: defaults) {
            let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in
                requests += 1
                return image
            })
            desktop.window.alphaValue = 0
            screens.append(desktop)
            return [desktop]
        }
        defer { model.stop() }
        let window = ControlPanel.makeWindow(model: model)
        defer { window.close() }
        window.alphaValue = 0
        window.orderFrontRegardless()
        model.resetScreens()
        let original = try await renderedMap(model)
        model.located(.unavailable)
        window.contentView?.layoutSubtreeIfNeeded()
        let preview = try #require(model.preview)
        let bounds = preview.bounds
        try #require(bounds.isEmpty == false)
        for online in [false, true] {
            model.settings.wallpaperEnabled = false
            model.setOnline(online)
            window.contentView?.layoutSubtreeIfNeeded()
            #expect(model.preview === preview)
            #expect(preview.bounds == bounds)
            #expect(model.previewMap?.id == original.id)
            #expect(screens.last?.window.isVisible == false)
            model.settings.wallpaperEnabled = true
            window.contentView?.layoutSubtreeIfNeeded()
            #expect(model.preview === preview)
            #expect(preview.bounds == bounds)
            #expect(model.previewMap?.id == original.id)
            #expect(model.loadingMap == false)
            #expect(screens.last?.artwork?.id == original.id)
            #expect(screens.last?.window.isVisible == true)
        }
        #expect(requests == 1)
        model.settings.placeNames.toggle()
        let relabeled = try await renderedMap(model)
        #expect(relabeled.background === image)
        #expect(requests == 1)

        model.settings.wallpaperEnabled = false
        model.settings.mapStyle = .explore
        #expect(model.previewMap?.id == relabeled.id)
        model.settings.wallpaperEnabled = true
        #expect(model.previewMap?.id == relabeled.id)
        let explore = try await renderedMap(model)
        #expect(explore.style == .explore)
        #expect(requests == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func wallpaperOffCancelsMapLoadingAndStaysOffUntilExplicitlyEnabled() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let (loading, started) = AsyncStream<Void>.makeStream()
        let (pending, finish) = AsyncStream<Void>.makeStream()
        let (completed, stopped) = AsyncStream<Bool>.makeStream()
        var requests = [GeoPoint]()
        let provider = AppleImagery { map, _, _ in
            requests.append(map.center)
            if requests.count == 2 {
                started.finish()
                for await _ in pending {}
                stopped.yield(Task.isCancelled)
                stopped.finish()
            }
            return image
        }
        var screens = [Desktop]()
        let model = try AppModel(atlas: MapData(), defaults: defaults) {
            let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
            desktop.window.alphaValue = 0
            screens.append(desktop)
            return [desktop]
        }
        defer { model.stop() }
        model.setOnline(true)
        model.resetScreens()
        let originalMap = try await renderedMap(model)
        let original = try #require(screens.first)
        #expect(original.window.isVisible)
        model.settings.mapStyle = .explore
        for await _ in loading {}
        model.settings.wallpaperEnabled = false
        finish.finish()
        for await cancelled in completed { #expect(cancelled) }
        #expect(original.window.isVisible == false)
        #expect(original.artwork == nil)
        #expect(model.previewMap?.id == originalMap.id)
        #expect(model.loadingMap == false)
        #expect(model.mapError == nil)
        #expect(model.canRetryImagery == false)
        #expect(model.locationHalo == .hidden)

        model.setOnline(false)
        model.setSleeping(true)
        model.resetScreens()
        model.setOnline(true)
        model.setSleeping(false)
        model.desktopDidReturn()
        model.retryImagery()
        model.located(.fix(GeoPoint(latitude: 48, longitude: 2)))
        #expect(model.center == .seattle)
        let next = GeoPoint(latitude: 35.68, longitude: 139.76)
        model.choose(point: next, name: "Tokyo")
        model.settings.span = 300
        model.settings.flights = true
        model.settings.flights = false
        #expect(Preferences.load(from: defaults).wallpaperEnabled == false)
        #expect(screens.count == 1)
        #expect(model.loadingMap == false)
        #expect(model.previewMap == nil)
        model.settings.wallpaperEnabled = true
        let restored = try await renderedMap(model)
        #expect(restored.style == .explore)
        #expect(requests == [.seattle, .seattle, next])
        #expect(screens.count == 2)
        #expect(screens.last?.window.isVisible == true)
        #expect(Preferences.load(from: defaults).wallpaperEnabled)
    }

    @Test func launchingWithTheWallpaperOffDoesNotCreateDesktops() throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(wallpaperEnabled: false, automatic: true).save(to: defaults)
        let model = try AppModel(atlas: MapData(), defaults: defaults) {
            Issue.record("A disabled wallpaper must not create windows on launch")
            return []
        }
        defer { model.stop() }
        model.start()
        #expect(model.waitingForLocation == false)
        #expect(model.loadingMap == false)
        #expect(model.settings.automatic)
    }

    @Test(.timeLimit(.minutes(1)))
    func themeSwitchReusesSatelliteOfflineAndRefreshesExploreOnReconnect() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(appearance: .light, flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var requests: [MapAppearance] = []
        let provider = AppleImagery { _, appearance, _ in
            requests.append(appearance)
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        let satellite = try await renderedMap(model)
        let shade = try #require(desktop.window.contentView?.layer?.sublayers?.first?.sublayers?.first)
        #expect(shade.isHidden)
        model.setOnline(false)
        model.settings.appearance = .dark
        #expect(!shade.isHidden)
        #expect(model.isDark)
        #expect(model.previewMap?.id == satellite.id)
        #expect(!model.loadingMap)
        #expect(Preferences.load(from: defaults).appearance == .dark)
        model.setOnline(true)
        #expect(requests == [MapAppearance(.satellite)])

        model.settings.mapStyle = .explore
        let dark = try await renderedMap(model)
        #expect(!dark.lightExplore)
        // The outgoing satellite tree keeps its shade throughout the dissolve.
        let explore = try #require(desktop.window.contentView?.layer?.sublayers?.first)
        #expect(shade.superlayer !== explore)
        #expect(explore.contents as AnyObject === dark.background)
        model.setOnline(false)
        model.settings.appearance = .light
        #expect(!model.isDark)
        #expect(model.previewMap?.id == dark.id)
        #expect(requests.count == 2)
        model.setOnline(true)
        let light = try await renderedMap(model)
        #expect(light.lightExplore)
        #expect(requests == [MapAppearance(.satellite), MapAppearance(.explore, dark: true), MapAppearance(.explore)])
    }

    @Test(.timeLimit(.minutes(1)))
    func widthChangesOnlyLoadOnReleaseAndUnitsPreserveTheMap() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(span: 640, flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var requests = 0
        let provider = AppleImagery { _, _, _ in
            requests += 1
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        let original = try await renderedMap(model)
        model.editMapWidth(true)
        model.mapWidth = 180
        model.mapWidth = 516.8
        #expect(model.mapWidth == 516.8)
        #expect(Preferences.load(from: defaults).span == 640)
        #expect(model.previewMap?.id == original.id)
        #expect(model.loadingMap == false)

        model.editMapWidth(false)
        let resized = try await renderedMap(model)
        #expect(resized.id != original.id)
        #expect(requests == 2)
        #expect(Preferences.load(from: defaults).span == 517)

        model.settings.units = .imperial
        #expect(Preferences.load(from: defaults).units == .imperial)
        #expect(model.mapWidth == 517)
        #expect(model.loadingMap == false)
        #expect(model.previewMap?.id == resized.id)
        #expect(requests == 2)

        model.mapWidth = 518
        #expect(Preferences.load(from: defaults).span == 518)
    }

    @Test(.timeLimit(.minutes(1)))
    func exploreKeepsCachedAppearanceUntilWake() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Preferences(span: 180, mapStyle: .explore, appearance: .light, flights: false, satellites: false)
        settings.save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var requests: [MapAppearance] = []
        let provider = AppleImagery { _, appearance, _ in
            requests.append(appearance)
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        let explore = try await renderedMap(model)
        #expect(explore.style == .explore)
        #expect(explore.lightExplore)

        model.setSleeping(true)
        model.settings.appearance = .dark
        model.settings.palette = .twilight
        let cached = try await renderedMap(model)
        #expect(cached.lightExplore)
        #expect(cached.background === image)
        #expect(requests == [MapAppearance(.explore)])

        model.setSleeping(false)
        let refreshed = try await renderedMap(model)
        #expect(refreshed.style == .explore)
        #expect(refreshed.lightExplore == false)
        #expect(requests == [MapAppearance(.explore), MapAppearance(.explore, dark: true)])

        model.settings.mapStyle = .satellite
        let satellite = try await renderedMap(model)
        #expect(satellite.style == .satellite)
        model.settings.appearance = .light
        #expect(model.loadingMap == false)
        #expect(model.previewMap?.id == satellite.id)
        #expect(requests.count == 3)
    }

    @Test(.timeLimit(.minutes(1)))
    func failedStyleAndRegionChangesKeepTheImageButOnlyMatchingMapsStayLive() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var attempts = 0
        let provider = AppleImagery { _, _, _ in
            attempts += 1
            if attempts == 2 || attempts == 4 { throw URLError(.notConnectedToInternet) }
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        let original = try await renderedMap(model)
        model.settings.mapStyle = .explore
        let retained = try await renderedMap(model)
        #expect(retained.id == original.id)
        #expect(desktop.artwork?.id == original.id)
        #expect(model.mapError == nil, "A transient failure gets a silent first retry.")
        #expect(model.canRetryImagery)

        model.retryImagery()
        let updated = try await renderedMap(model)
        #expect(updated.style == .explore)
        #expect(model.mapError == nil)
        #expect(model.canRetryImagery == false)

        model.choose(point: GeoPoint(latitude: 48, longitude: 2), name: "New location")
        await waitForMap(model)
        #expect(model.previewMap?.id == updated.id)
        #expect(model.previewWaiting && model.previewIsPlaceholder)
        #expect(desktop.artwork == nil)
        #expect(desktop.displayedSnapshot?.artwork.id == updated.id)
        #expect(desktop.window.isOpaque && desktop.window.isVisible)
        #expect(desktop.hasHoverTargets == false)
        #expect(model.canRetryImagery)

        model.choose(point: GeoPoint(latitude: 90, longitude: 0), name: "North Pole")
        #expect(model.previewMap?.id == updated.id)
        #expect(model.canRetryImagery == false)
        #expect(model.mapError != nil)
        #expect(desktop.mapState == .unsupported)
        model.desktopDidReturn()
        #expect(desktop.window.isVisible && desktop.window.isOpaque)
        #expect(attempts == 4)

        model.choose(point: .seattle, name: "Seattle")
        #expect(desktop.artwork?.id == updated.id)
        #expect(model.previewIsPlaceholder == false)
        #expect(model.previewWaiting == false)
        #expect(model.loadingMap == false)
        #expect(attempts == 4)
    }

    enum ReturnEvent: CaseIterable { case space, briefCover, prolongedCover, panel }

    @Test(.timeLimit(.minutes(1)), arguments: ReturnEvent.allCases)
    func revealRecoversMissingFirstMapOnce(_ event: ReturnEvent) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        var attempts = 0
        let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in
            attempts += 1
            if attempts == 1 { throw URLError(.timedOut) }
            return image
        })
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        await waitForMap(model)
        try #require(desktop.mapState == .unavailable)
        #expect(desktop.window.isVisible && desktop.window.ignoresMouseEvents)
        #expect(desktop.window.isOpaque == false)
        // A newly ordered window may start occluded until AppKit draws it.
        desktop.checkOcclusion { _ in false }
        desktop.checkOcclusion { _ in true }
        #expect(desktop.mapState == .unavailable)
        switch event {
        case .space: model.desktopDidReturn()
        case .briefCover:
            desktop.checkOcclusion { _ in false }
            desktop.checkOcclusion { _ in true }
        case .prolongedCover:
            desktop.setCovered(true)
            desktop.checkOcclusion { _ in true }
        case .panel: model.setPanelVisible(true)
        }
        try #require(model.loadingMap)
        model.desktopDidReturn()
        let restored = try await renderedMap(model)
        #expect(desktop.window.isOpaque)
        #expect(model.canRetryImagery == false)
        desktop.window.orderOut(nil)
        model.desktopDidReturn()
        #expect(desktop.window.isVisible)
        #expect(model.previewMap?.id == restored.id)
        #expect(model.loadingMap == false)
        #expect(attempts == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func sleepCancelsTheRequestAndWakeLoadsOnlyTheNewRegion() async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(flights: false, satellites: false).save(to: defaults)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let (cancelled, stop) = AsyncStream.makeStream(of: Bool.self)
        var requests = [GeoPoint]()
        let provider = AppleImagery { map, _, _ in
            requests.append(map.center)
            if requests.count == 1 {
                start.finish()
                defer { stop.yield(Task.isCancelled); stop.finish() }
                try await Task.sleep(for: .seconds(10))
            }
            return image
        }
        let desktop = Desktop(frame: frame, scale: 1, imagery: provider)
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, makeDesktops: { [desktop] })
        defer { model.stop() }
        model.resetScreens()
        for await _ in started {}
        model.setSleeping(true)
        for await wasCancelled in cancelled { #expect(wasCancelled) }
        let next = GeoPoint(latitude: 35.68, longitude: 139.76)
        model.choose(point: next, name: "Tokyo")
        await waitForMap(model)
        #expect(requests == [.seattle])
        #expect(model.previewMap == nil)
        #expect(model.mapError != nil)
        model.setSleeping(false)
        let updated = try await renderedMap(model)
        #expect(updated.background === image)
        #expect(requests == [.seattle, next])
        #expect(model.mapError == nil)
    }
}
