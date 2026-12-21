import Foundation

/// Match a flight call sign or the satellite name shown on the map.
struct TrafficSubscription: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case flight, satellite }

    let kind: Kind
    let value: String
    let pattern: SubscriptionPattern?
    var isHidden = false

    var isRegex: Bool { pattern != nil }
    var id: String { isRegex ? "regex:\(kind.rawValue):\(value)" : "\(kind.rawValue):\(matchKey)" }

    func matches(_ other: Self) -> Bool {
        kind == other.kind && isRegex == other.isRegex && matchKey == other.matchKey
    }

    var matchKey: String {
        // Preserve patterns verbatim. Uppercasing escapes such as \d would invert them.
        kind == .flight && !isRegex ? Self.flightKey(value) : value
    }

    init?(kind: Kind, value: String, isRegex: Bool = false) {
        self.kind = kind
        if isRegex {
            guard let pattern = SubscriptionPattern(value) else { return nil }
            self.pattern = pattern
            self.value = value
            return
        }
        pattern = nil
        let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.contains(where: \.isNewline) else { return nil }
        switch kind {
        case .flight:
            let code = Self.compactFlight(input)
            guard (2...8).contains(code.utf8.count),
                  code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            self.value = code
        case .satellite:
            let name = Self.satelliteKey(input)
            guard name.count <= 48, name.contains(where: \.isLetter),
                  name != "NORAD", !name.hasPrefix("NORAD ") else { return nil }
            self.value = name
        }
    }

    private static func compactFlight(_ input: String) -> String {
        input.uppercased().filter { !$0.isWhitespace && $0 != "-" }
    }

    static func flightKey(_ callsign: String) -> String {
        let code = compactFlight(callsign)
        // Keep the transmitted prefix. Only ignore numeric padding for known
        // three-letter operators, preserving registrations and mixed suffixes.
        let prefix = String(code.prefix(3))
        if operators.contains(prefix), let number = UInt(code.dropFirst(3)) {
            return prefix + String(number)
        }
        return code
    }

    /// Restore the call sign that the old ticket-number subscription tracked.
    /// Never interpret new entries, regex patterns or live reports as tickets.
    var migratedFromTicketNumber: Self {
        guard kind == .flight, !isRegex,
              let airline = Self.legacyAirlines[String(value.prefix(2))],
              let number = UInt(value.dropFirst(2)) else { return self }
        return Self(kind: .flight, value: airline + String(number)) ?? self
    }

    static func satelliteKey(_ input: String) -> String {
        input.split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
    }

    private enum CodingKeys: CodingKey { case kind, value, noradID, isRegex, isHidden }

    static func legacySatelliteID(from decoder: any Decoder) throws -> String? {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard try fields.decode(Kind.self, forKey: .kind) == .satellite,
              try fields.decodeIfPresent(Bool.self, forKey: .isRegex) != true else { return nil }
        let value = try fields.decode(String.self, forKey: .value)
        let digits = value.hasPrefix("NORAD ") ? String(value.dropFirst(6)) : value
        guard digits.allSatisfy(\.isNumber), let number = Int(digits), number > 0 else { return nil }
        if let id = try fields.decodeIfPresent(String.self, forKey: .noradID), id != String(number) { return nil }
        return String(number)
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(kind, forKey: .kind)
        try fields.encode(value, forKey: .value)
        if isRegex { try fields.encode(true, forKey: .isRegex) }
        if isHidden { try fields.encode(true, forKey: .isHidden) }
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try fields.decode(Kind.self, forKey: .kind)
        let value = try fields.decode(String.self, forKey: .value)
        let isRegex = try fields.decodeIfPresent(Bool.self, forKey: .isRegex) ?? false
        // Older catalog selections included an object ID. Keep their name
        // and let it match every satellite currently using that name.
        if fields.contains(.noradID) {
            let id = try fields.decode(String.self, forKey: .noradID)
            guard kind == .satellite, !isRegex, id.allSatisfy(\.isNumber), let number = Int(id), number > 0 else {
                throw DecodingError.dataCorruptedError(forKey: .noradID, in: fields,
                                                       debugDescription: "Invalid legacy satellite selection")
            }
        }
        guard let subscription = Self(kind: kind, value: value, isRegex: isRegex) else {
            throw DecodingError.dataCorruptedError(forKey: .value, in: fields,
                                                   debugDescription: "Invalid traffic subscription")
        }
        self = subscription
        isHidden = try fields.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
    }

    // Common IATA → ICAO designators checked against https://flightfog.com/airlines/
    // and https://www.aspm.faa.gov/aspmhelp/index/ASQP___Carrier_Codes_And_Names.html.
    // These aliases do not resolve codeshares or determine the operating carrier.
    private static let legacyAirlines = [
        "3U": "CSC", "5X": "UPS", "6E": "IGO", "9C": "CQH", "AA": "AAL", "AC": "ACA",
        "AF": "AFR", "AI": "AIC", "AM": "AMX", "AS": "ASA", "AY": "FIN", "B6": "JBU",
        "BA": "BAW", "BR": "EVA", "CA": "CCA", "CI": "CAL", "CX": "CPA", "CZ": "CSN",
        "DL": "DAL", "EK": "UAE", "EY": "ETD", "F9": "FFT", "FM": "CSH", "FR": "RYR",
        "FX": "FDX", "HO": "DKH", "HU": "CHH", "HX": "CRK", "IB": "IBE", "JL": "JAL",
        "JX": "SJX", "KE": "KAL", "KL": "KLM", "LH": "DLH", "LX": "SWR", "MF": "CXA",
        "MH": "MAS", "MU": "CES", "NH": "ANA", "NZ": "ANZ", "OO": "SKW", "OS": "AUA",
        "OZ": "AAR", "QF": "QFA", "QR": "QTR", "QX": "QXE", "SC": "CDG", "SQ": "SIA",
        "TG": "THA", "TK": "THY", "TR": "TGW", "U2": "EZY", "UA": "UAL", "VN": "HVN",
        "VS": "VIR", "WN": "SWA", "WS": "WJA", "Y4": "VOI", "ZH": "CSZ"
    ]
    static let operators = Set(legacyAirlines.values)
}
