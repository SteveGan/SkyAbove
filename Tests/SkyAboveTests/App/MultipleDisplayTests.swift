import AppKit
import CoreLocation
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct MultipleDisplayTests {
    private let tokyo = GeoPoint(latitude: 35.68, longitude: 139.69)
    private let paris = GeoPoint(latitude: 48.86, longitude: 2.35)

    @MainActor
    private final class Screens {
        let first = DisplayInfo(id: "A", name: "Monitor", frame: CGRect(x: 0, y: 0, width: 600, height: 360), scale: 2)
        let second = DisplayInfo(id: "B", name: "Monitor", frame: CGRect(x: 600, y: -140, width: 360, height: 640), scale: 1)
        var connected = [DisplayInfo]()
        var desktops = [Desktop]()
        var calls = [String: Int]()
        let manager = TestLocationManager()
        let image: CGImage

        init() throws {
            _ = NSApplication.shared
            image = try #require(Canvas.image(size: CGSize(width: 48, height: 48), scale: 1) { _ in })
            connected = [first, second]
        }

        func makeModel(_ defaults: UserDefaults, aircraft: FlightService = FlightService()) throws -> AppModel {
            try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft,
                         location: LocationSource(manager: manager), makeDesktops: { [self] in
                desktops = connected.map { display in
                    let desktop = Desktop(display: display, imagery: AppleImagery { [weak self, image] _, _, _ in
                        self?.calls[display.id, default: 0] += 1
                        return image
                    })
                    desktop.window.alphaValue = 0
                    return desktop
                }
                return desktops
            })
        }
    }

    private func fixture(aircraft: FlightService = FlightService(),
                         _ run: @MainActor (Screens, AppModel, UserDefaults) async throws -> Void) async throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(span: 420, flights: false, satellites: false, placeNames: false, hasChosenLocation: true)
            .save(to: defaults)
        let screens = try Screens()
        let model = try screens.makeModel(defaults, aircraft: aircraft)
        defer { model.stop() }
        model.resetScreens()
        await waitForMaps(model)
        try await run(screens, model, defaults)
    }

    private func waitForMaps(_ model: AppModel) async {
        while model.loadingMap {
            await withCheckedContinuation { signal in
                withObservationTracking { _ = model.loadingMap } onChange: { signal.resume() }
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func independentEditsDoNotReloadOtherScreensAndSurviveRelaunch() async throws {
        try await fixture { screens, model, defaults in
            let a = screens.desktops[0], b = screens.desktops[1]
            let original = try #require(a.artwork)
            #expect(model.displayMode == .independent)
            #expect(model.selectedDisplayID == "A")
            model.selectedDisplayID = "B"
            #expect(model.previewMap?.id == b.artwork?.id)
            #expect(model.settings.span == 420)
            model.choose(point: tokyo, name: "Tokyo")
            model.settings.mapStyle = .explore
            model.settings.span = 300
            model.settings.flights = true
            model.settings.satellites = true
            model.settings.placeNames = true
            model.settings.units = .imperial
            await waitForMaps(model)
            #expect(a.artwork?.id == original.id)
            #expect(a.map?.center == .seattle)
            #expect(b.map?.center == tokyo)
            #expect(b.artwork?.style == .explore)
            model.selectedDisplayID = "A"
            #expect(model.previewMap?.id == original.id)
            #expect(model.settings.span == 420)
            #expect(!model.settings.flights && !model.settings.satellites && !model.settings.placeNames)
            #expect(model.settings.units == .imperial)
            #expect(screens.calls["A"] == 1)
            model.stop()
            screens.connected.reverse()
            let reopened = try screens.makeModel(defaults)
            defer { reopened.stop() }
            reopened.resetScreens()
            await waitForMaps(reopened)
            #expect(reopened.selectedDisplayID == "B")
            #expect(reopened.center == tokyo)
            #expect(reopened.settings.flights && reopened.settings.satellites && reopened.settings.placeNames)
            #expect(reopened.settings.span == 300)
            reopened.selectedDisplayID = "A"
            #expect(reopened.center == .seattle)
            #expect(reopened.settings.mapStyle == .satellite)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func flightsFollowTheEnabledDisplayEvenWhenEditingAnotherMap() async throws {
        try await confirmation("one flight query for Tokyo") { downloaded in
            let aircraft = FlightService { request in
                downloaded()
                let url = try #require(request.url)
                #expect(url.path.contains("/lat/36/lon/140/"))
                let http = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                let json = """
                {"now":\(Date.now.timeIntervalSince1970 * 1_000),"ac":[
                 {"hex":"abc","flight":"JL1","lat":35.7,"lon":139.7,"alt_baro":30000,"gs":360,"track":90,"seen_pos":0}
                ]}
                """
                return (Data(json.utf8), http)
            }
            try await fixture(aircraft: aircraft) { screens, model, _ in
                model.selectedDisplayID = "B"
                model.choose(point: tokyo, name: "Tokyo")
                model.settings.flights = true
                await waitForMaps(model)
                model.selectedDisplayID = "A"
                model.setOnline(true)
                let deadline = ContinuousClock.now + .seconds(5)
                while screens.desktops[1].trackedIDs.isEmpty && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(screens.desktops[1].trackedIDs.count == 1)
                #expect(model.flightCount == 0)
                model.choose(point: tokyo, name: "Tokyo")
                await waitForMaps(model)
                #expect(screens.desktops[0].trackedIDs.isEmpty)
                #expect(model.flightCount == 0)
                model.selectedDisplayID = "B"
                #expect(model.flightCount == 1)
                model.settings.flights = false
                #expect(model.flightCount == 0)
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func spanUsesExactlyOneDotAndRestoresAnchorAndIndependentMaps() async throws {
        try await fixture { screens, model, defaults in
            model.selectedDisplayID = "B"
            model.choose(point: tokyo, name: "Tokyo")
            model.displayMode = .span
            #expect(model.selectedDisplayID == "B")
            #expect(model.center == tokyo)
            model.choose(point: paris, name: "Paris")
            model.settings.span = 500
            await waitForMaps(model)
            let a = screens.desktops[0], b = screens.desktops[1]
            #expect(a.artwork?.annotations.count == 0)
            #expect(b.artwork?.annotations.count == 1)
            #expect(b.map?.center == paris)
            let left = try #require(a.map), right = try #require(b.map)
            #expect(left.pointsPerKM == 640.0 / 500 && left.pointsPerKM == right.pointsPerKM)
            let edge = left.coordinate(at: CGPoint(x: 600, y: 120))
            let offset = right.project(edge)
            #expect(abs(offset.x) < 1e-6 && abs(offset.y - 260) < 1e-6)
            model.selectedDisplayID = "A"
            await waitForMaps(model)
            #expect(a.map?.center == paris)
            #expect(a.artwork?.annotations.count == 1)
            #expect(b.artwork?.annotations.count == 0)
            model.selectedDisplayID = "B"
            screens.connected = [screens.first]
            model.resetScreens()
            await waitForMaps(model)
            #expect(model.selectedDisplayID == "A")
            #expect(screens.desktops[0].map?.center == paris)
            #expect(screens.desktops[0].artwork?.annotations.count == 1)
            model.stop()

            let reopened = try screens.makeModel(defaults)
            defer { reopened.stop() }
            reopened.resetScreens()
            #expect(reopened.displayMode == .span)
            #expect(reopened.selectedDisplayID == "A")
            screens.connected.append(screens.second)
            reopened.resetScreens()
            await waitForMaps(reopened)
            #expect(reopened.selectedDisplayID == "B")
            #expect(reopened.center == paris)
            #expect(reopened.settings.span == 500)
            reopened.displayMode = .independent
            reopened.selectedDisplayID = "B"
            #expect(reopened.center == tokyo)
            #expect(reopened.settings.span == 420)
            reopened.selectedDisplayID = "A"
            #expect(reopened.center == .seattle)
            reopened.displayMode = .span
            #expect(reopened.center == paris)
            #expect(reopened.selectedDisplayID == "B")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func delayedLocationOnlyMovesRequestingScreensAndOneFixServesBoth() async throws {
        try await fixture { screens, model, defaults in
            model.startFollowing()
            #expect(model.waitingForLocation)
            model.selectedDisplayID = "B"
            #expect(!model.waitingForLocation)
            model.choose(point: tokyo, name: "Tokyo")
            let manager = screens.manager
            manager.delegate?.locationManager?(CLLocationManager(), didUpdateLocations: [
                CLLocation(latitude: paris.latitude, longitude: paris.longitude)
            ])
            await waitForMaps(model)
            #expect(!model.settings.automatic && !model.hasLocationFix)
            #expect(model.center == tokyo)
            #expect(screens.desktops[0].map?.center == paris)
            #expect(screens.desktops[1].map?.center == tokyo)
            model.startFollowing()
            #expect(model.hasLocationFix && model.center == paris)
            #expect(manager.requests == 1)
            model.choose(point: tokyo, name: "Tokyo")
            model.selectedDisplayID = "A"
            #expect(model.center == paris && model.hasLocationFix)
            let saved = DisplayPreferences.load(from: defaults)
            #expect(saved.profiles["A"]?.fixedCenter == .seattle)
            #expect(saved.profiles["B"]?.fixedCenter == tokyo)
            model.located(.denied)
            #expect(model.center == .seattle)
            model.selectedDisplayID = "B"
            #expect(model.locationNote == nil)
            #expect(model.center == tokyo)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func calibrationReprojectsOnceAndStaysWithThePanel() async throws {
        try await fixture { screens, model, defaults in
            model.displayMode = .span
            await waitForMaps(model)
            let a = screens.desktops[0], b = screens.desktops[1]
            let monitor = CGSize(width: 600, height: 360)
            let portrait = CGSize(width: 180, height: 320)
            let before = screens.calls
            model.setCalibratedSizes(["A": monitor, "B": portrait])
            await waitForMaps(model)
            #expect(model.selectedDisplayID == "A")
            #expect(a.map?.size == monitor)
            #expect(b.map?.size == portrait)
            #expect(screens.calls["A"] == (before["A"] ?? 0) + 1)
            #expect(screens.calls["B"] == (before["B"] ?? 0) + 1)
            let calls = screens.calls
            model.setCalibratedSizes(["A": .zero, "B": monitor])
            #expect(screens.calls == calls)
            #expect(model.calibratedSize(for: screens.first) == monitor)
            #expect(model.calibratedSize(for: screens.second) == portrait)
            model.displayMode = .independent
            await waitForMaps(model)
            #expect(b.map?.size == screens.second.frame.size)
            model.stop()

            screens.connected = [screens.first]
            let reopened = try screens.makeModel(defaults)
            defer { reopened.stop() }
            reopened.resetScreens()
            #expect(reopened.calibratedSize(for: screens.first) == monitor)
            reopened.setCalibratedSizes([:])
            #expect(reopened.calibratedSize(for: screens.first) == nil)
            screens.connected.append(screens.second)
            reopened.resetScreens()
            #expect(reopened.calibratedSize(for: screens.second) == portrait)
            reopened.displayMode = .span
            reopened.setCalibratedSizes([:])
            await waitForMaps(reopened)
            #expect(reopened.calibratedSize(for: screens.second) == nil)
            #expect(screens.desktops[1].map?.size == screens.second.frame.size)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [0, 1])
    func eachPanelRendersTheSamePhysicalDistanceOnBothAxes(anchor: Int) async throws {
        try await fixture { screens, model, _ in
            let external = DisplayInfo(id: "A", name: "External", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                       scale: 2, physicalSize: CGSize(width: 598.38, height: 340.77))
            let laptop = DisplayInfo(id: "B", name: "Laptop", frame: CGRect(x: 126, y: -982, width: 1512, height: 982),
                                     scale: 2, physicalSize: CGSize(width: 301.21, height: 195.63))
            screens.connected = [external, laptop]
            model.resetScreens()
            model.selectedDisplayID = screens.connected[anchor].id
            model.displayMode = .span
            let physical = try #require(screens.connected[anchor].physicalSize)
            let expected = 10 * physical.width / Double(model.settings.span)

            for pass in 0...1 {
                if pass == 1 {
                    // Change logical resolution and backing scale without resizing either physical panel.
                    screens.connected[0] = DisplayInfo(id: "A", name: external.name,
                        frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), scale: 1,
                        physicalSize: external.physicalSize)
                    model.resetScreens()
                }
                await waitForMaps(model)
                var zoom = [Double]()
                for desktop in screens.desktops {
                    let display = desktop.display
                    let mm = try #require(display.physicalSize)
                    let map = try #require(desktop.map)
                    let root = try #require(desktop.window.contentView?.layer)
                    let base = try #require(root.sublayers?.first)
                    let overlay = try #require(root.sublayers?.last)
                    let units = 10 * map.pointsPerKM
                    let step = base.convert(CGPoint(x: units, y: units), to: root)
                    #expect(abs(step.x * mm.width / display.frame.width - expected) < 0.001)
                    #expect(abs(step.y * mm.height / display.frame.height - expected) < 0.001)
                    // A movement on the common animation layer must scale exactly like the map.
                    let start = overlay.convert(CGPoint.zero, to: root)
                    let end = overlay.convert(CGPoint(x: units, y: units), to: root)
                    #expect(abs(end.x - start.x - step.x) < 0.001)
                    #expect(abs(end.y - start.y - step.y) < 0.001)
                    zoom.append(map.snapshotSize.width / map.mercatorRect.width)
                }
                #expect(abs(zoom[0] - zoom[1]) < 1e-10)
                let upper = try #require(screens.desktops[0].map)
                let lower = try #require(screens.desktops[1].map)
                let seam = lower.coordinate(at: CGPoint(x: lower.size.width / 2, y: lower.size.height))
                #expect(abs(upper.project(seam).y) < 1e-6)
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func switchingSpanAnchorRetainsEachImageAndThePreviouslyVisiblePreview() async throws {
        try await fixture { screens, model, _ in
            model.displayMode = .span
            await waitForMaps(model)
            let images = screens.desktops.map { $0.artwork?.id }
            let preview = try #require(model.previewMap)
            model.selectedDisplayID = "B"
            #expect(model.previewWaiting && model.previewIsPlaceholder)
            #expect(model.previewMap?.id == preview.id)
            #expect(screens.desktops.map { $0.displayedSnapshot?.artwork.id } == images)
            #expect(screens.desktops.allSatisfy { $0.window.isVisible && $0.window.isOpaque })
            #expect(screens.desktops.allSatisfy { $0.snapshot == nil && $0.waitingForMap })
            model.desktopDidReturn()
            await waitForMaps(model)
            #expect(model.previewWaiting == false)
            #expect(model.previewMap?.id == screens.desktops[1].artwork?.id)
            #expect(model.previewMap?.id != preview.id)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func offlineResizeFillsTheNewWindowWithItsOwnMapUntilWakeAndReconnect() async throws {
        try await fixture { screens, model, _ in
            let original = try #require(screens.desktops[0].artwork)
            let second = try #require(screens.desktops[1].artwork)
            model.setOnline(false)
            for size in [CGSize(width: 350, height: 660), CGSize(width: 720, height: 420)] {
                let prior = screens.desktops[0]
                screens.connected[0] = DisplayInfo(id: "A", name: "Monitor", frame: CGRect(origin: .zero, size: size),
                                                   scale: 1)
                model.resetScreens()
                await waitForMaps(model)
                let screen = screens.desktops[0]
                let root = try #require(screen.window.contentView?.layer)
                let map = try #require(root.sublayers?.first)
                #expect(prior.window.isVisible == false)
                #expect(screen.window.isVisible && screen.window.isOpaque)
                #expect(screen.displayedSnapshot?.artwork.id == original.id)
                #expect(screen.artwork == nil)
                #expect(map.frame.contains(root.bounds.insetBy(dx: 0.01, dy: 0.01)))
                #expect(model.previewMap?.id == original.id)
                #expect(screens.desktops[1].artwork?.id == second.id)
            }
            model.setSleeping(true)
            model.setOnline(true)
            #expect(screens.calls == ["A": 1, "B": 1])
            model.setSleeping(false)
            await waitForMaps(model)
            #expect(screens.calls == ["A": 2, "B": 1])
            #expect(model.previewIsPlaceholder == false)
            #expect(model.previewMap?.size == screens.connected[0].frame.size)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func independentRearrangementReusesBothMapsEvenOffline() async throws {
        try await fixture { screens, model, _ in
            let original = screens.desktops.map { $0.artwork?.id }
            model.setOnline(false)
            let b = screens.second
            screens.connected[1] = DisplayInfo(id: b.id, name: b.name,
                                               frame: b.frame.offsetBy(dx: -960, dy: 170), scale: b.scale)
            model.resetScreens()
            #expect(!model.loadingMap && model.mapError == nil)
            #expect(screens.desktops.map { $0.artwork?.id } == original)
            #expect(screens.calls == ["A": 1, "B": 1])
            model.settings.wallpaperEnabled = false
            model.displayMode = .span
            model.selectedDisplayID = "B"
            model.settings.span = 350
            #expect(!model.loadingMap && model.previewMap == nil)
            #expect(screens.desktops.allSatisfy { !$0.window.isVisible })
            #expect(screens.calls == ["A": 1, "B": 1])
        }
    }
}
