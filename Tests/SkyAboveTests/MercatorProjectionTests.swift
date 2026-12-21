import MapKit
import Testing
@testable import SkyAbove

struct MercatorProjectionTests {
    private let landscape = CGSize(width: 1728, height: 1080)

    @Test(arguments: [
        GeoPoint.seattle, .init(latitude: -33.86, longitude: 151.21),
        .init(latitude: 80, longitude: 179.99), .init(latitude: -80, longitude: -179.99),
        .init(latitude: 0, longitude: 180)
    ])
    func matchesMapKitAcrossViewport(center: GeoPoint) throws {
        for size in [landscape, CGSize(width: 720, height: 1280)] {
            let map = try #require(Projection(mercatorCenter: center, size: size, span: 1000))
            let rect = map.mercatorRect
            let midpoint = MKMapPoint(CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude))
            #expect(abs(rect.midX - midpoint.x) < 1e-6)
            #expect(abs(rect.midY - midpoint.y) < 1e-6)
            #expect(abs(rect.width / rect.height - size.width / size.height) < 1e-12)
            #expect(map.coordinate(at: map.origin) == center)
            for u in [0.0, 0.37, 0.5, 1] {
                for v in [0.0, 0.5, 0.72, 1] {
                    let pixel = CGPoint(x: size.width * u, y: size.height * v)
                    let position = MKMapPoint(x: rect.minX + rect.width * u, y: rect.maxY - rect.height * v).coordinate
                    let expected = GeoPoint(latitude: position.latitude, longitude: position.longitude)
                    let actual = map.coordinate(at: pixel)
                    #expect(actual.isValid)
                    #expect(actual.distance(to: expected) < 1e-7)
                    let projected = map.project(expected)
                    #expect(hypot(projected.x - pixel.x, projected.y - pixel.y) < 1e-7)
                }
            }
        }
    }

    @Test(arguments: [0.0, 47.6062, -70.0])
    func maintainsLocalScaleAndContainsAllVisiblePoints(latitude: Double) throws {
        let center = GeoPoint(latitude: latitude, longitude: -122.3321)
        let map = try #require(Projection(mercatorCenter: center, size: landscape, span: 640))
        #expect(abs(map.pointsPerKM - Double(landscape.width) / 640) < 1e-12)
        let east = map.project(center.moved(bearing: 90, kilometers: 0.01))
        let north = map.project(center.moved(bearing: 0, kilometers: 0.01))
        #expect(abs(east.x - map.origin.x - map.pointsPerKM * 0.01) < 1e-6)
        #expect(abs(north.y - map.origin.y - map.pointsPerKM * 0.01) < 1e-6)
        var farthest = 0.0
        for i in 0...10 {
            for j in 0...10 {
                let point = CGPoint(x: Double(i) * landscape.width / 10, y: Double(j) * landscape.height / 10)
                farthest = max(farthest, center.distance(to: map.coordinate(at: point)))
            }
        }
        #expect(abs(map.radius - farthest) < 1e-8)
    }

    @Test(arguments: [179.99, -179.99])
    func followsEastboundFlightsAcrossTheDateLine(longitude: Double) throws {
        let center = GeoPoint(latitude: -17, longitude: longitude)
        let map = try #require(Projection(mercatorCenter: center, size: landscape, span: 180))
        let rect = map.mercatorRect
        #expect(rect.minX < 0 || rect.maxX > MKMapRect.world.width)
        let previous = map.project(.init(latitude: -17, longitude: 179.98))
        let current = map.project(.init(latitude: -17, longitude: -179.98))
        #expect(previous.x < map.origin.x)
        #expect(current.x > map.origin.x)
        #expect(current.x - previous.x < 5 * map.pointsPerKM)
    }

    @Test(arguments: [-84.0, 84.0])
    func allowsTheFullViewportUpToTheMapKitLimit(latitude: Double) {
        let center = GeoPoint(latitude: latitude, longitude: 0)
        let size = CGSize(width: 800, height: 800)
        #expect(Projection(mercatorCenter: center, size: size, span: 180) != nil)
        // At 84°, the 85° MapKit limit lies about 121 km from the center.
        #expect(Projection(mercatorCenter: center, size: size, span: 236) != nil)
        #expect(Projection(mercatorCenter: center, size: size, span: 640) == nil)
        let pole = GeoPoint(latitude: latitude.sign == .minus ? -90 : 90, longitude: 0)
        #expect(Projection(mercatorCenter: pole, size: size, span: 180) == nil)
    }

    @Test func rejectsInvalidExtents() {
        for span in [0.0, -5, .nan, .infinity, 50_000] {
            #expect(Projection(mercatorCenter: .seattle, size: landscape, span: span) == nil)
        }
        #expect(Projection(mercatorCenter: .seattle, size: .zero, span: 640) == nil)
        #expect(Projection(mercatorCenter: .init(latitude: 0, longitude: 181), size: landscape, span: 640) == nil)
    }
}
