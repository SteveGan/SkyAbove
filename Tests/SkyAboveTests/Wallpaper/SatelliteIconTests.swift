import AppKit
import Testing
@testable import SkyAbove

struct SatelliteIconTests {
    private let map: Projection

    init() throws {
        let size = CGSize(width: 64, height: 64)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
    }

    @Test(arguments: [
        ("25544", "ZARYA", Marker.Kind.satellite, Marker.Icon.iss),
        ("25544", "STARLINK-1234", .satellite, .iss),
        ("44713", "STARLINK-1007", .satellite, .starlink),
        ("60123", "STARLINK-11072 [DTC]", .satellite, .starlink),
        ("44057", "ONEWEB-0012", .satellite, .satellite),
        ("48274", "TIANGONG", .satellite, .satellite),
        ("20580", "ISS", .satellite, .satellite),
        ("44713", "STARLINK-1007", .aircraft, .airliner),
        ("25544", "ISS", .aircraft, .airliner)
    ])
    func selectsIconByKindIDAndLabel(id: String, label: String, kind: Marker.Kind, icon: Marker.Icon) throws {
        let marker = try #require(Marker(id: id, label: label, kind: kind, current: map.center,
                                         previous: map.center, map: map))
        #expect(marker.icon == icon)
        #expect(marker.kind == kind)
    }

    @Test(arguments: ["STARLINK-1007", "HUBBLE"], [13.99, 14.0, 14.01])
    @MainActor func starlinkSharesTheSatelliteHoverRadius(label: String, distance: Double) throws {
        let marker = try #require(Marker(id: "1", label: label, kind: .satellite, current: map.center,
                                         previous: map.center, map: map))
        let root = CALayer()
        root.bounds = map.bounds
        let traffic = TrafficLayer(parent: root, scale: 2, palette: .pacific)
        traffic.update([marker], labels: true, fadeChanges: false, at: 0)
        traffic.updateHover(.zero, at: 0)
        let pointer = CGPoint(x: marker.point.x + distance, y: marker.point.y)
        let dwell = traffic.updateHover(pointer, at: 0.1)
        #expect((dwell != nil) == (distance <= 14))
    }

    @Test(arguments: Palette.allCases, [false, true])
    @MainActor func distinctShapesShareTheSatelliteFill(palette: Palette, lightExplore: Bool) throws {
        let color = palette.trafficColors(lightExplore: lightExplore).satellite
        let root = CALayer()
        root.bounds = map.bounds
        let layer = TrafficLayer(parent: root, scale: 2, palette: palette, lightExplore: lightExplore)

        // Compare solid fill areas without pinning the shape or antialiased edges to specific pixels.
        func fill(_ id: String, _ label: String) throws -> Set<Int> {
            let item = try #require(Marker(id: id, label: label, kind: .satellite, current: map.center,
                                           previous: map.center, map: map))
            layer.update([item], labels: false, fadeChanges: false)
            let image = try #require(Canvas.image(size: map.size, scale: 2) { root.render(in: $0) })
            let bytes = try #require(image.dataProvider?.data as Data?)
            return Set(stride(from: 0, to: bytes.count, by: 4).filter { i in
                guard bytes[i + 3] == 255 else { return false }
                let rgb = Int(bytes[i]) << 16 | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2])
                return rgb == color
            })
        }
        let starlink = try fill("44713", "STARLINK-1007")
        let ordinary = try fill("20580", "HUBBLE")
        let shapes = try [fill("25544", "ISS"), starlink, ordinary]
        #expect(shapes.contains(where: \.isEmpty) == false)
        #expect(Set(shapes).count == 3)
        #expect(starlink.count < ordinary.count)
    }
}
