import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct FollowHaloTests {
    private let map: Projection
    private let parent = CALayer()
    private let traffic: TrafficLayer

    init() throws {
        map = try #require(Projection(mercatorCenter: .seattle, size: CGSize(width: 720, height: 480), span: 640))
        parent.frame = map.bounds
        traffic = TrafficLayer(parent: parent, scale: 2, palette: .pacific)
    }

    private func marker(_ kind: Marker.Kind) throws -> Marker {
        try #require(Marker(id: "1", label: "Test", kind: kind, current: .seattle, previous: .seattle, map: map))
    }

    @Test func followsTheLocationPulseClockAndRespectsReducedMotion() throws {
        // Keep animations on detached layers until the assertions have inspected them.
        CATransaction.begin()
        defer { CATransaction.commit() }
        let flight = try marker(.aircraft)
        traffic.update([flight], labels: false, at: 11, focusedID: flight.id)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let wave = try #require(group.sublayers?.first)
        #expect(wave.name == "SkyAbove.followHalo")
        #expect(wave.backgroundColor == MapPainter.locationBlue.ink())
        #expect(wave.position == .zero)
        let reference = CALayer()
        MapLayers.Halo.pulsing.apply(to: reference, coreRadius: MapPainter.locationRadius, at: 11)
        let pulse = try #require(wave.animation(forKey: "pulse"))
        let location = try #require(reference.animation(forKey: "pulse"))
        #expect(wave.bounds == reference.bounds)
        #expect(pulse.duration == location.duration)
        #expect(pulse.timeOffset == location.timeOffset)
        traffic.update([flight], labels: false, at: 12, focusedID: flight.id)
        #expect(wave.animation(forKey: "pulse")?.beginTime == pulse.beginTime)
        traffic.update([flight], labels: false, fadeChanges: false, at: 13, focusedID: flight.id)
        #expect(wave.animation(forKey: "pulse") == nil)
        #expect(wave.opacity == 0.22)
        traffic.update([flight], labels: false, at: 14, focusedID: flight.id)
        #expect(wave.animation(forKey: "pulse") != nil)
        traffic.update([flight], labels: false, at: 15)
        #expect(wave.superlayer == nil)
        #expect(group.zPosition == flight.kind.depth(subscribed: false))
    }

    @Test func switchingFocusRestoresTheSubscriptionWaveWithoutStackingPulses() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        var satellite = try marker(.satellite)
        let flight = try marker(.aircraft)
        traffic.update([satellite], labels: false, focusedID: satellite.id)
        let group = try #require(parent.sublayers?.first?.sublayers?.first)
        let wave = try #require(group.sublayers?.first)
        satellite.subscriptionLabel = satellite.label
        traffic.update([satellite], labels: false, focusedID: satellite.id)
        let disc = try #require(group.sublayers?.first { $0.name == "SkyAbove.subscriptionDisc" })
        let caption = try #require(group.sublayers?.first { $0.name == "SkyAbove.subscriptionCaption" })
        #expect(group.sublayers?.filter { $0.animation(forKey: "pulse") != nil } == [wave])
        #expect(wave.name == "SkyAbove.followHalo")
        #expect(wave.backgroundColor == MapPainter.locationBlue.ink())
        #expect(wave.cornerRadius > disc.cornerRadius)
        traffic.update([satellite, flight], labels: false, focusedID: flight.id)
        #expect(wave.name == "SkyAbove.subscriptionHalo")
        #expect(wave.backgroundColor == disc.backgroundColor)
        #expect(disc.superlayer === group)
        #expect(caption.superlayer === group)
        #expect(group.zPosition == satellite.kind.depth(subscribed: true))
        #expect(traffic.nearestID(to: flight.point, radius: 1) == flight.id)

        // Turning off Watchlist while following removes only the watchlist styling.
        traffic.update([satellite], labels: false, focusedID: satellite.id)
        satellite.subscriptionLabel = nil
        traffic.update([satellite], labels: false, focusedID: satellite.id)
        #expect(disc.superlayer == nil)
        #expect(caption.superlayer == nil)
        #expect(wave.name == "SkyAbove.followHalo")
        #expect(group.sublayers?.filter { $0.animation(forKey: "pulse") != nil } == [wave])
    }
}
