import Foundation

/// adsb.fi v2 lookups and v3 regions use Unix milliseconds for the snapshot
/// and seconds for each position's age.
struct FlightFeed: Decodable {
    private let now: Double
    private let ac: [Row]
    private let msg: String?

    private struct Row: Decodable {
        let report: Report?

        init(from decoder: any Decoder) {
            // A single incomplete, grounded or malformed report must not discard the entire snapshot.
            report = try? Report(from: decoder)
        }
    }

    // A malformed optional field must not discard an otherwise usable position.
    private struct ReportText: Decodable {
        let value: String

        init(from decoder: any Decoder) {
            let text = try? decoder.singleValueContainer().decode(String.self)
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            value = trimmed.contains(where: \.isNewline) ? "" : trimmed
        }
    }

    private struct Report: Decodable {
        // Decode the required numbers first. Ground reports have the string
        // "ground" here, so avoid cleaning optional text for discarded rows.
        let alt_baro: Double
        let lat, lon, gs, track, seen_pos: Double
        let hex: String
        let flight, t, category, r: ReportText?

        func observation(in snapshot: Date, receivedAt: Date) -> Flight? {
            let point = GeoPoint(latitude: lat, longitude: lon)
            let observedAt = snapshot.addingTimeInterval(-seen_pos)
            guard point.isValid, seen_pos >= 0, receivedAt.timeIntervalSince(observedAt) <= Flight.lifetime,
                  (0...360).contains(track), (0...1_500).contains(gs), hex.isEmpty == false else {
                return nil
            }
            let callsign = flight?.value ?? ""
            let code = t?.value.uppercased() ?? ""
            let shape = AircraftShape(typeCode: code, category: category?.value)
            // An airborne helicopter can hover. Ground reports already fail alt_baro decoding.
            guard gs > 0 || shape == .helicopter else { return nil }
            let validCode = (2...4).contains(code.utf8.count)
                && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let registration = r?.value.uppercased() ?? ""
            // Normalize actual ICAO addresses across v2 and v3. Other feed
            // identifiers are opaque and must retain their original spelling.
            let address = hex.utf8.count == 6 && hex.allSatisfy(\.isHexDigit) ? hex.lowercased() : hex
            return Flight(id: address, label: callsign,
                          heading: track, observedAt: observedAt, origin: point, speedKnots: gs,
                          shape: shape,
                          typeCode: validCode ? code : nil, altitudeFeet: alt_baro,
                          registration: registration.isEmpty ? nil : registration)
        }
    }

    func flights(receivedAt: Date, matching lookup: FlightLookup? = nil) throws -> [Flight] {
        if lookup != nil, let msg, msg.lowercased() != "no error" {
            throw URLError(.badServerResponse)
        }
        let snapshot = Date(timeIntervalSince1970: now / 1_000)
        guard (-5...Flight.lifetime).contains(receivedAt.timeIntervalSince(snapshot)) else {
            throw URLError(.cannotParseResponse)
        }
        var unique = [String: Flight]()
        for row in ac {
            guard let flight = row.report?.observation(in: snapshot, receivedAt: receivedAt) else { continue }
            if let existing = unique[flight.id], existing.observedAt >= flight.observedAt { continue }
            unique[flight.id] = flight
        }
        let flights = unique.values.sorted { $0.id < $1.id }
        if let lookup { return flights.filter(lookup.matches) }
        return flights
    }
}
