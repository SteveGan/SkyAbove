import Foundation
import Testing
@testable import SkyAbove

struct FlightHoverTests {
    private func report(_ fields: String) throws -> Flight {
        let json = """
        {"now":1700000000000,"ac":[
          {"hex":"123abc","lat":48,"lon":-122,"track":80,"seen_pos":1,\(fields)}
        ]}
        """
        let feed = try JSONDecoder().decode(FlightFeed.self, from: Data(json.utf8))
        let flights = try feed.flights(receivedAt: Date(timeIntervalSince1970: 1_700_000_000))
        return try #require(flights.first)
    }

    @Test func showsCallsignTypeBarometricAltitudeAndGroundSpeed() throws {
        let flight = try report(#""flight":"UAL123  ","t":" b738 ","alt_baro":35000,"gs":459,"tas":420"#)
        #expect(flight.label == "UAL123")
        #expect(flight.typeCode == "B738")
        #expect(flight.shape == .large)
        #expect(flight.altitudeFeet == 35_000)
        #expect(flight.hoverLabel(for: .metric) == "UAL123 · B738\n10,668 m · 850 km/h")
        #expect(flight.hoverLabel(for: .imperial) == "UAL123 · B738\n35,000 ft · 528 mph")
    }

    @Test(arguments: [
        #""flight":"  ""#, #""t":" ""#, #""t":false"#, #""flight":"BAD\nID","t":"M\nD""#, #""t":"<bad>""#
    ])
    func fallsBackToHexAndOmitsUnavailableType(fields: String) throws {
        let flight = try report(#""alt_baro":-150,"gs":105.1,"category":"A7",\#(fields)"#)
        #expect(flight.shape == .helicopter)
        #expect(flight.typeCode == nil)
        #expect(flight.hoverLabel(for: .metric) == "123ABC\n-46 m · 195 km/h")
        #expect(flight.hoverLabel(for: .imperial) == "123ABC\n-150 ft · 121 mph")
    }

    @Test func roundsAndGroupsWithoutChangingTheFlightSpeed() throws {
        let flight = try report(#""flight":"TEST1","alt_baro":1024.8,"gs":540.5"#)
        #expect(flight.speedKnots == 540.5)
        #expect(flight.hoverLabel(for: .metric) == "TEST1\n312 m · 1,001 km/h")
        #expect(flight.hoverLabel(for: .imperial) == "TEST1\n1,025 ft · 622 mph")
    }

    @Test func omitsMissingAltitudeInBothUnitSystems() {
        let flight = Flight(id: "123abc", label: "TEST1", heading: 90, observedAt: .distantPast,
                            origin: .seattle, speedKnots: 100)
        #expect(flight.hoverLabel(for: .metric) == "TEST1\n185 km/h")
        #expect(flight.hoverLabel(for: .imperial) == "TEST1\n115 mph")
    }
}
