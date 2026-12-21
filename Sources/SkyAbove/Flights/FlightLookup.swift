import Foundation

/// A single exact lookup. Never send a free-text search or a list of identifiers.
struct FlightLookup: Hashable, Sendable {
    enum Kind: String, CaseIterable, Hashable, Sendable { case callsign, hex, registration }

    let kind: Kind
    let value: String
    private let matchKey: String

    init?(_ input: String, kind: Kind) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.allSatisfy(\.isASCII) else { return nil }
        let code = trimmed.uppercased()
        self.kind = kind
        switch kind {
        case .callsign:
            guard let call = TrafficSubscription(kind: .flight, value: code) else { return nil }
            // Preserve the transmitted digits for adsb.fi. For local matches,
            // apply the same operator-specific zero padding rules as Watchlist.
            value = call.value
            matchKey = call.matchKey
        case .hex:
            guard code.count == 6, code.allSatisfy(\.isHexDigit) else { return nil }
            value = code
            matchKey = code
        case .registration:
            guard (2...10).contains(code.count),
                  code.first != "-", code.last != "-", code.count(where: { $0 == "-" }) <= 1,
                  code.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
            value = code
            matchKey = code
        }
    }

    /// Some airline callsigns (e.g. ACA123) are also valid hex addresses.
    /// This is only a suggestion. Users can always choose the other field.
    static func suggestedKind(for input: String) -> Kind {
        let code = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if TrafficSubscription.operators.contains(String(code.prefix(3))) { return .callsign }
        if Self(code, kind: .hex) != nil { return .hex }
        if code.contains("-") || (code.first == "N" && code.dropFirst().first?.isNumber == true) {
            return .registration
        }
        return .callsign
    }

    func matches(_ flight: Flight) -> Bool {
        switch kind {
        case .callsign: flight.subscriptionKey == matchKey
        case .hex: flight.id.uppercased() == matchKey
        case .registration: flight.registration?.uppercased() == matchKey
        }
    }
}
