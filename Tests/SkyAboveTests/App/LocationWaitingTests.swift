import CoreLocation
import Foundation
import Observation
import Testing
@testable import SkyAbove

@MainActor
final class TestLocationManager: LocationManaging {
    var authorizationStatus: CLAuthorizationStatus = .authorizedAlways
    var location: CLLocation?
    weak var delegate: (any CLLocationManagerDelegate)?
    var desiredAccuracy = kCLLocationAccuracyBest
    var distanceFilter = kCLDistanceFilterNone
    private(set) var authorizations = 0
    private(set) var requests = 0
    private(set) var starts = 0
    private(set) var stops = 0

    func requestWhenInUseAuthorization() { authorizations += 1 }
    func requestLocation() { requests += 1 }
    func startUpdatingLocation() { starts += 1 }
    func stopUpdatingLocation() { stops += 1 }
}

@MainActor
struct LocationWaitingTests {
    private func withModel(
        wait: @escaping @MainActor (Duration) async throws -> Void = { _ in },
        _ body: @MainActor (AppModel, TestLocationManager) async throws -> Void
    ) async throws {
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = TestLocationManager()
        let model = try AppModel(atlas: MapData(), defaults: defaults, location: LocationSource(manager: manager),
                                 makeDesktops: { [] }, locationWait: wait)
        defer { model.stop() }
        try await body(model, manager)
    }

    @Test(.timeLimit(.minutes(1)))
    func slowFixShowsHelpAfterTenSecondsThenRecentersWhenAvailable() async throws {
        try await withModel(wait: { duration in
            #expect(duration == .seconds(10))
        }) { model, manager in
            model.startFollowing()
            model.startFollowing()
            try #require(model.waitingForLocation)
            #expect(model.locationNote == nil)
            #expect(manager.requests == 1)
            let stops = manager.stops

            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking {
                _ = model.waitingForLocation
            } onChange: {
                signal.finish()
            }
            for await _ in changes {}

            #expect(model.waitingForLocation == false)
            #expect(model.locationNote?.contains("Wi-Fi") == true)
            #expect(model.center == .seattle)
            #expect(manager.stops == stops)
            let location = CLLocation(latitude: 48, longitude: 2)
            manager.delegate?.locationManager?(CLLocationManager(), didUpdateLocations: [location])
            #expect(model.locationNote == nil)
            #expect(model.hasLocationFix)
            #expect(model.center == GeoPoint(latitude: 48, longitude: 2))
            #expect(manager.starts == 1)
        }
    }

    @Test func permissionResetWhileAsleepDiscardsPreviousAutomaticLocation() async throws {
        try await withModel { model, manager in
            manager.location = CLLocation(latitude: 48, longitude: 2)
            model.startFollowing()
            try #require(model.hasLocationFix)
            model.setSleeping(true)
            manager.authorizationStatus = .notDetermined
            model.setSleeping(false)
            #expect(manager.authorizations == 1)
            #expect(manager.requests == 1)
            #expect(model.hasLocationFix == false)
            #expect(model.center == .seattle)
            #expect(model.waitingForLocation)
            manager.location = nil
            manager.authorizationStatus = .authorizedAlways
            manager.delegate?.locationManagerDidChangeAuthorization?(CLLocationManager())
            #expect(manager.requests == 2)
            #expect(model.hasLocationFix == false)
        }
    }

    @Test func repeatedRequestKeepsTheCachedFixVisible() async throws {
        try await withModel { model, manager in
            manager.location = CLLocation(latitude: 48, longitude: 2)
            model.startFollowing()
            try #require(model.hasLocationFix)
            #expect(model.waitingForLocation == false)
            let requests = manager.requests
            let starts = manager.starts
            model.startFollowing()
            #expect(model.waitingForLocation == false)
            #expect(model.locationNote == nil)
            #expect(model.center == GeoPoint(latitude: 48, longitude: 2))
            #expect(manager.requests == requests)
            #expect(manager.starts == starts)
        }
    }

    enum Resolution: CaseIterable { case fix, fixedCity, wallpaperOff }

    @Test(.timeLimit(.minutes(1)), arguments: Resolution.allCases)
    func endingTheWaitCancelsPendingHelp(_ resolution: Resolution) async throws {
        let started = AsyncStream<Void>.makeStream()
        let timer = AsyncStream<Void>.makeStream()
        let finished = AsyncStream<Void>.makeStream()
        try await withModel(wait: { _ in
            started.continuation.finish()
            for await _ in timer.stream {}
            #expect(Task.isCancelled)
            finished.continuation.finish()
        }) { model, _ in
            model.startFollowing()
            for await _ in started.stream {}
            switch resolution {
            case .fix: model.located(.fix(.seattle))
            case .fixedCity: model.choose(point: .seattle, name: "Seattle")
            case .wallpaperOff: model.settings.wallpaperEnabled = false
            }
            timer.continuation.finish()
            for await _ in finished.stream {}
            #expect(model.waitingForLocation == false)
            #expect(model.locationNote == nil)
        }
    }
}
