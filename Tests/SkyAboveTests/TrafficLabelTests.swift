import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct TrafficLabelTests {
    private let map: Projection
    private let parent = CALayer()
    private let traffic: TrafficLayer
    private let start = CACurrentMediaTime()

    init() throws {
        let size = CGSize(width: 1200, height: 900)
        map = try #require(Projection(mercatorCenter: .seattle, size: size, span: 640))
        parent.frame = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 1, palette: .pacific, labelMode: .automatic)
    }

    private func draw(satelliteY: Double, at seconds: Double, labels: Bool = true,
                      animated: Bool = true, others: [Marker] = []) throws {
        func marker(_ kind: Marker.Kind, y: Double) throws -> Marker {
            let location = map.coordinate(at: CGPoint(x: 300, y: y))
            return try #require(Marker(id: "1", label: "TEST", kind: kind, current: location, previous: location,
                                       map: map, duration: animated ? 1 : 0))
        }
        let pair = try [marker(.aircraft, y: 400), marker(.satellite, y: satelliteY)]
        traffic.update(pair + others, labels: labels, at: start + seconds)
    }

    private func names(count: Int = 2) throws -> [CALayer] {
        let containers = try #require(parent.sublayers?.first?.sublayers)
        try #require(containers.count == count)
        return try containers.map { try #require($0.sublayers?.last) }
    }

    @Test func staticMapShowsEveryWellSpacedAircraftAndSatelliteName() throws {
        let markers = try (0..<20).map { index in
            let point = CGPoint(x: 100 + 220 * (index % 5), y: 120 + 210 * (index / 5))
            let location = map.coordinate(at: point)
            let kind: Marker.Kind = index.isMultiple(of: 2) ? .aircraft : .satellite
            return try #require(Marker(id: String(index), label: "TEST\(index)", kind: kind,
                                       current: location, previous: location, map: map))
        }
        traffic.update(markers, labels: true, fadeChanges: false, at: start)
        for label in try names(count: markers.count) {
            #expect(label.contents != nil)
            #expect(label.isHidden == false)
            #expect(label.opacity == 1)
        }
    }

    @Test func fastPassFadesBothNamesBetweenClearEndpoints() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        try draw(satelliteY: 320, at: 0)
        let labels = try names()
        for label in labels {
            #expect(label.isHidden == false)
            #expect(label.opacity == 1)
        }
        try draw(satelliteY: 480, at: 1)
        for label in labels {
            #expect(label.isHidden == false)
            let fade = try #require(label.animation(forKey: "opacity") as? CAKeyframeAnimation)
            #expect(abs(fade.beginTime - start - 1) < 1e-6)
            let values = try #require(fade.values as? [NSNumber]).map(\.doubleValue)
            #expect(values.first == 1)
            #expect(values.last == 1)
            let mid = values.count / 2
            #expect(values[mid] == 0)
            #expect(values[..<mid].contains { $0 > 0 && $0 < 1 })
            #expect(values[mid...].contains { $0 > 0 && $0 < 1 })
        }
    }

    @Test func namesStayHiddenThroughContactThenReturn() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        try draw(satelliteY: 320, at: 0)
        let labels = try names()
        try draw(satelliteY: 400, at: 1)
        for label in labels {
            #expect(label.opacity == 0)
            #expect(label.animation(forKey: "opacity") != nil)
        }
        try draw(satelliteY: 400, at: 2)
        for label in labels {
            #expect(label.opacity == 0)
            #expect(label.animation(forKey: "opacity") == nil)
        }
        try draw(satelliteY: 480, at: 3)
        for label in labels {
            let fade = try #require(label.animation(forKey: "opacity") as? CAKeyframeAnimation)
            let values = try #require(fade.values as? [NSNumber])
            #expect(values.first == 0)
            #expect(values.last == 1)
            #expect(label.isHidden == false)
        }
    }

    @Test func fadeBeginsWhenContactIsJustBeyondTheNextUpdate() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        try draw(satelliteY: 280, at: 0)
        try draw(satelliteY: 360, at: 1)
        let labels = try names()
        let plane = try #require(labels.first)
        let partial = plane.opacity
        #expect(partial > 0 && partial < 1)

        try draw(satelliteY: 440, at: 2)
        let fade = try #require(plane.animation(forKey: "opacity") as? CAKeyframeAnimation)
        let values = try #require(fade.values as? [NSNumber])
        #expect(values.first?.floatValue == partial)
        #expect(values[values.count / 2] == 0)
    }

    @Test func crossingLeavesDistantNamesVisible() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let others = try (0..<6).map { i in
            let point = map.coordinate(at: CGPoint(x: 850, y: 100 + 120 * i))
            return try #require(Marker(id: "F\(i)", label: "F\(i)", kind: .aircraft,
                                       current: point, previous: point, map: map, duration: 1))
        }
        for (time, y) in [320.0, 400, 400, 480].enumerated() {
            try draw(satelliteY: y, at: Double(time), others: others)
            let layers = try #require(parent.sublayers?.first?.sublayers)
            for marker in others {
                let group = try #require(layers.first { $0.position == marker.point })
                let label = try #require(group.sublayers?.last)
                #expect(label.isHidden == false)
                #expect(label.opacity == 1)
            }
        }
    }

    @Test(arguments: [true, false])
    func stoppingAnimationOrDisablingLabelsCancelsFades(labels: Bool) throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        try draw(satelliteY: 320, at: 0)
        try draw(satelliteY: 400, at: 1)
        let layers = try names()
        try draw(satelliteY: 480, at: 1.5, labels: labels, animated: !labels)
        for label in layers {
            #expect(label.animation(forKey: "opacity") == nil)
            #expect(label.isHidden == !labels)
            if labels { #expect(label.opacity == 1) }
        }
    }
}
