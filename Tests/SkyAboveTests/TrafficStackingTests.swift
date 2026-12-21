import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct TrafficStackingTests {
    private let map: Projection

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
    }

    private func marker(_ id: String, _ kind: Marker.Kind, offset: Double) throws -> Marker {
        let point = CGPoint(x: map.origin.x + offset, y: map.origin.y)
        return try #require(Marker(id: id, label: id, kind: kind, current: map.coordinate(at: point),
                                   previous: map.coordinate(at: CGPoint(x: point.x - 60, y: point.y)), map: map))
    }

    @Test(arguments: [true, false])
    func satelliteStaysAboveAircraftWhenOrderChanges(satelliteFirst: Bool) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let plane = try marker("A", .aircraft, offset: 120)
        let orbit = try marker("S", .satellite, offset: -120)
        traffic.update(satelliteFirst ? [orbit, plane] : [plane, orbit], labels: true)
        let root = try #require(parent.sublayers?.first)
        let aircraft = try #require(root.sublayers?.first { $0.position == plane.point })
        let satellite = try #require(root.sublayers?.first { $0.position == orbit.point })

        let crossing = try marker("S", .satellite, offset: 120)
        traffic.update(satelliteFirst ? [plane, crossing] : [crossing, plane], labels: false)
        #expect(satellite.zPosition > aircraft.zPosition)
        #expect(root.sublayers?.last === satellite)
        for container in [aircraft, satellite] {
            #expect(container.superlayer === root)
            #expect(container.position == plane.point)
            let heading = try #require(container.sublayers?.first)
            #expect(heading.sublayers?.count == 1)
            let icon = try #require(heading.sublayers?.first)
            for layer in [container, heading, icon] {
                #expect(layer.isHidden == false)
                #expect(layer.opacity == 1)
            }
            #expect(icon.contents != nil)
            #expect(container.sublayers?.last?.isHidden == true)
        }
    }

    @Test(arguments: [Marker.Kind.aircraft, .satellite])
    func sameKindMarkersCanShareTheMapCenter(kind: Marker.Kind) throws {
        let parent = CALayer()
        parent.frame = map.bounds
        let traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific)
        let pair = try [marker("1", kind, offset: 0), marker("2", kind, offset: 0)]
        traffic.update(pair, labels: true)
        let root = try #require(parent.sublayers?.first)
        #expect(root.sublayers?.count { !$0.isHidden && $0.opacity == 1 } == 2)
    }
}
