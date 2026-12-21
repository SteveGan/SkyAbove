import CoreLocation
import Foundation
import Testing
@testable import SkyAbove

@MainActor
struct LocationSourceTests {
    private let manager = TestLocationManager()
    // Only supplies the delegate's required argument. All requests go to the fake.
    private let sender = CLLocationManager()

    private func sample(age: TimeInterval, accuracy: Double = 50, latitude: Double = 48) -> CLLocation {
        CLLocation(coordinate: .init(latitude: latitude, longitude: 2), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: .now.addingTimeInterval(-age))
    }

    @Test func cachedFixThenOneShotThenLowPowerTracking() {
        let source = LocationSource(manager: manager)
        manager.location = sample(age: 590)
        var points: [GeoPoint] = []
        source.onChange = { if case .fix(let point) = $0 { points.append(point) } }

        source.follow(true)
        #expect(points == [GeoPoint(latitude: 48, longitude: 2)])
        source.locationManagerDidChangeAuthorization(sender)
        #expect(manager.requests == 1)
        #expect(manager.starts == 0)
        #expect(manager.desiredAccuracy == kCLLocationAccuracyHundredMeters)
        #expect(manager.distanceFilter == kCLDistanceFilterNone)

        let newer = sample(age: 2, latitude: 49)
        source.locationManager(sender, didUpdateLocations: [newer])
        #expect(points.last == GeoPoint(latitude: 49, longitude: 2))
        #expect(manager.starts == 1)
        #expect(manager.desiredAccuracy == kCLLocationAccuracyKilometer)
        #expect(manager.distanceFilter == 5_000)
        source.locationManagerDidChangeAuthorization(sender)
        source.locationManager(sender, didUpdateLocations: [sample(age: 15)])
        #expect(manager.starts == 1)
        #expect(points.count == 2)

        source.follow(false)
        source.locationManager(sender, didUpdateLocations: [sample(age: 0)])
        #expect(points.count == 2)
        source.follow(true)
        #expect(points.count == 3)
        #expect(points.last == GeoPoint(latitude: 49, longitude: 2))
        #expect(manager.requests == 2)
    }

    @Test func rejectsBadCacheAndRecoversFromAnUnusableOneShot() {
        for invalid in [sample(age: 601), sample(age: -60), sample(age: 1, accuracy: -1),
                        sample(age: 1, latitude: 95)] {
            let source = LocationSource(manager: manager)
            manager.location = invalid
            var fixes = 0
            source.onChange = { if case .fix = $0 { fixes += 1 } }
            let starts = manager.starts
            source.follow(true)
            source.locationManager(sender, didUpdateLocations: [invalid])
            #expect(fixes == 0)
            #expect(manager.starts == starts + 1)
            source.locationManager(sender, didUpdateLocations: [sample(age: 700)])
            #expect(manager.distanceFilter == kCLDistanceFilterNone)
            source.locationManager(sender, didUpdateLocations: [sample(age: 1)])
            #expect(fixes == 1)
            #expect(manager.distanceFilter == 5_000)
            source.follow(false)
        }
    }

    @Test func temporaryFailureStillAllowsLaterLocationsAndExplicitRetry() {
        let source = LocationSource(manager: manager)
        var unavailable = 0
        var fixes = 0
        source.onChange = {
            if case .unavailable = $0 { unavailable += 1 }
            if case .fix = $0 { fixes += 1 }
        }
        source.follow(true)
        source.locationManager(sender, didFailWithError: CLError(.locationUnknown))
        #expect(unavailable == 1)
        #expect(manager.starts == 1)
        #expect(manager.distanceFilter == kCLDistanceFilterNone)
        source.locationManager(sender, didUpdateLocations: [sample(age: 1)])
        #expect(fixes == 1)
        source.follow(true)
        #expect(manager.stops == 1)
        #expect(manager.requests == 2)
    }

    @Test func onlyUsesCacheWhileAuthorizedAndDropsMemoryOnDenial() {
        manager.authorizationStatus = .notDetermined
        manager.location = sample(age: 10)
        let source = LocationSource(manager: manager)
        var fixes = 0
        var denied = 0
        source.onChange = {
            if case .fix = $0 { fixes += 1 }
            if case .denied = $0 { denied += 1 }
        }

        source.follow(true)
        source.locationManagerDidChangeAuthorization(sender)
        #expect(manager.authorizations == 1)
        #expect(manager.requests == 0)
        #expect(fixes == 0)
        manager.authorizationStatus = .authorizedAlways
        source.locationManagerDidChangeAuthorization(sender)
        #expect(fixes == 1)
        #expect(manager.requests == 1)

        manager.authorizationStatus = .denied
        source.locationManagerDidChangeAuthorization(sender)
        source.locationManager(sender, didUpdateLocations: [sample(age: 1)])
        #expect(denied == 1)
        #expect(manager.starts == 0)
        manager.location = nil
        manager.authorizationStatus = .authorizedAlways
        source.locationManagerDidChangeAuthorization(sender)
        #expect(manager.requests == 2)
        #expect(fixes == 1)
        source.follow(false)
        source.locationManagerDidChangeAuthorization(sender)
        #expect(manager.requests == 2)
    }
}
