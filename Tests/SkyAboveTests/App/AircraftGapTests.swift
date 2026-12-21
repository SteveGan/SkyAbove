import AppKit
import Observation
import Testing
@testable import SkyAbove

@MainActor
struct AircraftGapTests {
    private func waitUntil(_ ready: () -> Bool) async throws {
        while !ready() {
            try Task.checkCancellation()
            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = ready() } onChange: { signal.finish() }
            for await _ in changes {}
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [30, 60, 360, 720], [false, true])
    func recoversTheOriginalAircraftAfterExpiry(minutes: Int, sleepAndLand: Bool) async throws {
        _ = NSApplication.shared
        let suite = "SkyAbove.test.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences(span: 180, satellites: false, placeNames: false, hasChosenLocation: true).save(to: defaults)

        // Only the drawing clock advances. Anchor the return to wall time so
        // FlightService still checks the freshness of both injected snapshots.
        let end = Date.now
        let start = end.addingTimeInterval(-Double(minutes * 60))
        var sample = start
        let aircraft = Flight(id: "ab0123", label: "SKY1", heading: 90, observedAt: start,
                              origin: .seattle, speedKnots: 450)
        let destination = sleepAndLand ? GeoPoint(latitude: 47.45, longitude: -122.31)
            : GeoPoint.seattle.moved(bearing: 90, kilometers: 450 * 1.852 * Double(minutes) / 60)
        let (region, publishRegion) = AsyncStream<Void>.makeStream()
        let (lookup, publishLookup) = AsyncStream<Void>.makeStream()
        defer {
            publishRegion.finish()
            publishLookup.finish()
        }
        let service = FlightService { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            let rows: String
            let date: Date
            if url.path.contains("/v3/") {
                for await _ in region {}
                date = end.addingTimeInterval(-20)
                let ground = sleepAndLand ? """
                {"hex":"ab0123","flight":"SKY1","lat":47.45,"lon":-122.31,"alt_baro":"ground","gs":10,"track":90,"seen_pos":0},
                """ : ""
                rows = """
                \(ground){"hex":"cd0123","flight":"SKY1","lat":47.7,"lon":-122.4,"alt_baro":9000,"gs":250,"track":0,"seen_pos":0}
                """
            } else {
                #expect(url.path == "/api/v2/hex/AB0123")
                for await _ in lookup {}
                date = end
                rows = """
                {"hex":"AB0123","flight":"SKY2","lat":\(destination.latitude),"lon":\(destination.longitude),
                 "alt_baro":5000,"gs":220,"track":90,"seen_pos":0}
                """
            }
            let data = Data(#"{"now":\#(date.timeIntervalSince1970 * 1000),"ac":[\#(rows)]}"#.utf8)
            return (data, response)
        }
        let frame = CGRect(x: 0, y: 0, width: 480, height: 320)
        let image = try #require(Canvas.image(size: frame.size, scale: 1) { _ in })
        let desktop = Desktop(frame: frame, scale: 1, imagery: AppleImagery { _, _, _ in image })
        desktop.window.alphaValue = 0
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: service,
                                 location: LocationSource(manager: TestLocationManager()),
                                 makeDesktops: { [desktop] }, sampleDate: { sample })
        defer { model.stop() }
        model.resetScreens()
        model.setPanelVisible(true)
        model.setOnline(true)
        try model.followCandidate(.flight(aircraft))
        try await waitUntil { model.followChoices.contains(FollowTarget(flight: aircraft)) }
        let session = try #require(model.followSessionID)
        sample = start.addingTimeInterval(60)
        model.motionPreferencesChanged()
        #expect(model.followLost == false)
        #expect(model.center == aircraft.position(at: sample))
        let held = model.center
        sample.addTimeInterval(1)
        model.motionPreferencesChanged()
        #expect(model.followLost)
        #expect(model.followChoices.isEmpty)
        #expect(model.center == held)

        if sleepAndLand { model.setSleeping(true) }
        sample = end.addingTimeInterval(-20)
        if sleepAndLand { model.setSleeping(false) }
        else { model.motionPreferencesChanged() }
        publishRegion.finish()
        try await waitUntil { model.followChoices.contains { $0.rawID == "cd0123" } }
        #expect(model.followChoices.map(\.rawID) == ["cd0123"])
        #expect(model.followLost)
        #expect(model.center == held)
        #expect(desktop.map?.center == held)

        sample = end
        publishLookup.finish()
        try await waitUntil { model.followChoices.contains { $0.rawID == aircraft.id && $0.label == "SKY2" } }
        #expect(model.followSessionID == session)
        #expect(model.followTarget?.rawID == aircraft.id)
        #expect(model.followLost == false)
        #expect(model.center.distance(to: destination) < 0.001)
        #expect(desktop.map?.center == model.center)
        #expect(desktop.mapMotion?.coversView == true)

        sample.addTimeInterval(10)
        model.motionPreferencesChanged()
        let next = destination.moved(bearing: 90, kilometers: 220 * 1.852 * 10 / 3600)
        #expect(model.center.distance(to: next) < 0.001)
        #expect(desktop.map?.center == model.center)
    }
}
