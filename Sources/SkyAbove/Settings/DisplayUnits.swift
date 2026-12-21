import Foundation

enum DisplayUnits: String, Codable, Sendable {
    case metric, imperial

    static func miles(fromKilometers kilometers: Double) -> Double {
        Measurement(value: kilometers, unit: UnitLength.kilometers).converted(to: .miles).value
    }

    func widthLabel(kilometers: Int) -> String {
        switch self {
        case .metric: "\(kilometers.formatted()) km"
        case .imperial: "\(Int(Self.miles(fromKilometers: Double(kilometers)).rounded()).formatted()) mi"
        }
    }
}
