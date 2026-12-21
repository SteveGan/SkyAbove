import Foundation
import Testing
@testable import SkyAbove

struct ProjectionTests {
    @Test(arguments: [GeoPoint.seattle, .init(latitude: 0, longitude: 179.98),
                      .init(latitude: 89.9, longitude: 0), .init(latitude: -85, longitude: 40)])
    func distanceAlongGreatCircle(center: GeoPoint) {
        for heading in stride(from: 0.0, to: 360, by: 20) {
            let point = center.moved(bearing: heading, kilometers: 200)
            #expect(point.isValid)
            #expect(abs(point.distance(to: center) - 200) < 0.000001)
        }
    }
}
