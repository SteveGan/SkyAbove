import Foundation

/// A single airborne report. Ground track is measured clockwise from true north.
struct Flight: Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let subscriptionKey: String?
    let heading: Double
    let observedAt: Date
    let origin: GeoPoint
    let speedKnots: Double
    let shape: AircraftShape
    let typeCode: String?
    let altitudeFeet: Double?
    let registration: String?

    static let lifetime: TimeInterval = 60

    init(id: String, label callSign: String, heading: Double, observedAt: Date, origin: GeoPoint, speedKnots: Double,
         shape: AircraftShape = .unknown, typeCode: String? = nil, altitudeFeet: Double? = nil,
         registration: String? = nil) {
        self.id = id
        // Show the address when the call sign is missing, but never use it
        // to trigger a flight subscription.
        // Normalize once per report for all displays and animation samples.
        subscriptionKey = callSign.isEmpty ? nil : TrafficSubscription.flightKey(callSign)
        let label = callSign.isEmpty ? id.uppercased() : callSign
        self.label = label
        self.heading = heading
        self.observedAt = observedAt
        self.origin = origin
        self.speedKnots = speedKnots
        self.shape = shape
        self.typeCode = typeCode
        self.altitudeFeet = altitudeFeet
        self.registration = registration
    }

    /// Carry the report values through hit testing. Only a confirmed hover
    /// needs number formatting, and only in the selected display units.
    enum HoverLabel: Sendable, Equatable {
        case text(String)
        case aircraft(name: String, type: String?, altitudeFeet: Double?, speedKnots: Double, units: DisplayUnits)

        private static let numbers = IntegerFormatStyle<Int>(locale: Locale(identifier: "en_US"))

        var text: String {
            switch self {
            case .text(let label): return label
            case let .aircraft(name, type, altitudeFeet, speedKnots, units):
                let title = type.map { "\(name) · \($0)" } ?? name
                let speedKPH = speedKnots * 1.852
                let altitude: String?
                let speed: String?
                switch units {
                case .metric:
                    altitude = Self.measurement(altitudeFeet.map { $0 * 0.3048 }, "m")
                    speed = Self.measurement(speedKPH, "km/h")
                case .imperial:
                    altitude = Self.measurement(altitudeFeet, "ft")
                    speed = Self.measurement(DisplayUnits.miles(fromKilometers: speedKPH), "mph")
                }
                let details = [altitude, speed].compactMap { $0 }.joined(separator: " · ")
                return details.isEmpty ? title : "\(title)\n\(details)"
            }
        }

        private static func measurement(_ value: Double?, _ unit: String) -> String? {
            guard let value, let rounded = Int(exactly: value.rounded()) else { return nil }
            return "\(rounded.formatted(numbers)) \(unit)"
        }
    }

    func hoverDetails(for units: DisplayUnits) -> HoverLabel {
        .aircraft(name: label, type: typeCode, altitudeFeet: altitudeFeet, speedKnots: speedKnots, units: units)
    }

    func hoverLabel(for units: DisplayUnits) -> String {
        hoverDetails(for: units).text
    }

    /// An earlier sample sets the aircraft's heading in projected map coordinates.
    func position(at date: Date) -> GeoPoint? {
        let seconds = date.timeIntervalSince(observedAt)
        guard (-300...Self.lifetime).contains(seconds) else { return nil }
        return origin.moved(bearing: heading, kilometers: seconds * speedKnots * 1.852 / 3_600)
    }
}
