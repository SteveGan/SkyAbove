import AppKit
import Testing
@testable import SkyAbove

// Inspect the synthetic timestamps inside a transaction. Once committed,
// Core Animation can discard these already elapsed one-shot animations.
@MainActor
struct ChristmasTrailTests {
    private let root = CALayer()
    private let map: Projection
    private let traffic: TrafficLayer

    init() throws {
        let size = CGSize(width: 800, height: 500)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 360))
        root.bounds = map.bounds
        traffic = TrafficLayer(parent: root, scale: 1, palette: .pacific, style: .christmas, span: 360)
    }

    private var sparks: [CALayer] {
        let layers = root.sublayers?.first?.sublayers ?? []
        let field = layers.first { $0.name == "SkyAbove.christmasTrails" }
        return field?.sublayers?.flatMap { $0.sublayers ?? [] } ?? []
    }

    private func spark(at time: Double) -> CALayer? {
        sparks.first { $0.animation(forKey: "opacity")?.beginTime == time }
    }

    private func star(x: Double, y: Double, dx: Double, dy: Double) throws -> Marker {
        func place(_ t: Double) -> GeoPoint {
            map.coordinate(at: CGPoint(x: x + t * dx, y: y + t * dy))
        }
        return try #require(Marker(id: "1", label: "STAR", kind: .satellite, current: place(0),
                                   previous: place(-10), map: map, duration: 1, predicted: place(1)))
    }

    @Test func aTurnPreservesDepositsOnTheOldLegAndAnExitLetsThemDisperse() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let east = try star(x: 300, y: 200, dx: 20, dy: 0)
        let north = try star(x: 320, y: 200, dx: 0, dy: 20)
        traffic.update([east], labels: false, at: 100)
        let old = try #require(spark(at: 100.5))
        let count = sparks.count
        traffic.update([north], labels: false, at: 101)
        #expect(spark(at: 100.5) === old)
        #expect(abs(old.position.x - 310) < 0.001)
        #expect(abs(old.position.y - 200) < 0.001)
        let fresh = try #require(spark(at: 101.5))
        #expect(abs(fresh.position.x - 320) < 0.001)
        #expect(abs(fresh.position.y - 210) < 0.001)
        traffic.update([north], labels: false, at: 101)
        #expect(sparks.count == count)

        traffic.update([], labels: false, at: 101.75)
        #expect(spark(at: 102) == nil)
        #expect(spark(at: 100.5) === old)
        for tick in 102...108 { traffic.update([], labels: false, at: Double(tick)) }
        #expect(sparks.isEmpty)
    }

    @Test func earlyCourseChangeReplacesOnlyFutureEmissions() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let east = try star(x: 300, y: 200, dx: 20, dy: 0)
        let north = try star(x: 305, y: 200, dx: 0, dy: 20)
        traffic.update([east], labels: false, at: 100)
        let old = try #require(spark(at: 100))
        traffic.update([north], labels: false, at: 100.25)
        #expect(spark(at: 100) === old)
        let fresh = try #require(spark(at: 100.5))
        #expect(abs(fresh.position.x - 305) < 0.001)
        #expect(abs(fresh.position.y - 205) < 0.001)
        traffic.update([], labels: false, fadeChanges: false, at: 100.3)
        #expect(sparks.isEmpty)
    }

    @Test(arguments: [false, true])
    func pinnedStarLeavesDustAtItsFormerGroundPosition(cropped: Bool) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let crop = cropped ? CGAffineTransform(translationX: -40, y: 15).scaledBy(x: 0.6, y: 0.6) : .identity
        let next = try #require(Projection(mercatorCenter: map.center.moved(bearing: 65, kilometers: 7),
                                           size: map.size, span: 360))
        let camera = ArtworkCamera(map: map, next: next, transform: crop)
        let star = try #require(Marker(id: "1", label: "STAR", kind: .satellite, current: map.center,
                                       previous: map.center.moved(bearing: 245, kilometers: 70),
                                       map: map, duration: 1, predicted: next.center, nextMap: next, focusedID: "s1"))
        traffic.update([star.transformed(by: crop)], labels: false, at: 100, focusedID: star.id, artworkCamera: camera)
        for time in [100.0, 100.5, 101.0] {
            let spark = try #require(spark(at: time))
            let group = try #require(spark.superlayer)
            #expect(group.animation(forKey: "pan") != nil)
            let projected = root.convert(spark.position, from: group)
            let place = camera.coordinate(at: map.origin.applying(crop), after: time - 100)
            let expected = next.project(place).applying(crop)
            #expect(hypot(projected.x - expected.x, projected.y - expected.y) < 0.001)
        }
    }
}
