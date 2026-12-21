import Foundation

enum SatelliteCatalog {
    /// CelesTrak GP CSV has a fixed column order. Reject unexpected schemas
    /// and malformed rows rather than interpreting a shifted field as an angle.
    static func decode(_ data: Data, at date: Date) throws -> [Satellite] {
        let header = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT"
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let first = lines.first, first == header else { throw SatelliteError.unreadable }
        let timestamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var identifiers: Set<Int> = []
        var satellites: [Satellite] = []
        satellites.reserveCapacity(lines.count)
        for line in lines.dropFirst() {
            try Task.checkCancellation()
            let values = line.split(separator: ",", omittingEmptySubsequences: false)
            guard values.count == 17,
                  let number = Int(values[11]), number > 0,
                  let epoch = try? timestamp.parse(values[2] + "Z"),
                  abs(date.timeIntervalSince(epoch)) <= Satellite.maximumAge,
                  let motion = Double(values[3]), let e = Double(values[4]), let inclination = Double(values[5]),
                  let node = Double(values[6]), let perigee = Double(values[7]), let anomaly = Double(values[8]),
                  let bStar = Double(values[14]),
                  let orbit = NearEarthOrbit(revolutionsPerDay: motion, eccentricity: e, inclination: inclination,
                                             node: node, perigee: perigee, anomaly: anomaly, bStar: bStar),
                  identifiers.insert(number).inserted else { continue }

            let id = String(number)
            let name = String(values[0].prefix(48))
            // Station modules share an orbit with their parent.
            if (name.hasPrefix("ISS (") && id != Satellite.issID) || (name.hasPrefix("CSS (") && id != "48274") { continue }
            let label = switch id {
            case Satellite.issID: "ISS"
            case "48274": "TIANGONG"
            case "20580": "HUBBLE"
            default: name.isEmpty ? "NORAD \(number)" : name
            }
            satellites.append(Satellite(id: id, label: label, epoch: epoch, orbit: orbit))
        }
        guard !satellites.isEmpty else { throw SatelliteError.noCurrentOrbits }
        return satellites
    }
}
