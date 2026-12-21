import Foundation
import Testing
@testable import SkyAbove

struct SatelliteSearchTests {
    private let epoch = Date(timeIntervalSince1970: 1_797_502_052)

    @Test("An equatorial orbit skips propagation for a distant northern map")
    func distantPlane() throws {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: 15, eccentricity: 0.001,
                                                inclination: 0, node: 0, perigee: 0, anomaly: 0, bStar: 0))
        let north = NearEarthOrbit.SearchArea(center: .seattle, radiusKM: 525, siderealAngle: 0)
        #expect(orbit.subpoint(minutes: 0, siderealAngle: 0) != nil)
        #expect(orbit.subpoint(minutes: 0, siderealAngle: 0, near: north) == nil)
    }

    @Test("Search retains subpoints exactly at the center and on the edge through the full epoch window",
          arguments: [0.0, 51.63, 90, 98.7, 179.9], [0.001, 0.4])
    func boundary(inclination: Double, eccentricity: Double) throws {
        let orbit = try #require(NearEarthOrbit(revolutionsPerDay: eccentricity > 0.1 ? 7 : 15,
                                                eccentricity: eccentricity, inclination: inclination,
                                                node: 115.9, perigee: 136.8, anomaly: 223.3, bStar: 0.0001))
        let satellite = Satellite(id: "1", label: "Test", epoch: epoch, orbit: orbit)
        for offset in [-Satellite.maximumAge, -3_637, 0, 1_251, Satellite.maximumAge] {
            let time = epoch.addingTimeInterval(offset)
            let point = try #require(satellite.position(at: time))
            #expect(Satellite.nearby(in: [satellite], center: point, radiusKM: 0, at: time).count == 1)
            for bearing in [0.0, 90, 180, 270] {
                let center = point.moved(bearing: bearing, kilometers: 525)
                let radius = center.distance(to: point)
                #expect(Satellite.nearby(in: [satellite], center: center, radiusKM: radius, at: time).count == 1)
                #expect(Satellite.nearby(in: [satellite], center: center, radiusKM: radius.nextDown, at: time).isEmpty)
            }
        }
    }
}
