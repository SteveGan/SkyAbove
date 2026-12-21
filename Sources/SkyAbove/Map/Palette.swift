import CoreGraphics

enum Palette: String, CaseIterable, Codable, Sendable {
    case pacific = "Pacific"
    case twilight = "Twilight"
    case graphite = "Graphite"

    private var inks: (flight: Int, satellite: Int, text: Int) {
        switch self {
        case .pacific: (0xffd297, 0x69f3ea, 0xf4f7fb)
        case .twilight: (0xffcd88, 0xc3c1ff, 0xfff3ed)
        case .graphite: (0xfffffa, 0x88ccf5, 0xf0f4f7)
        }
    }

    var flight: Int { inks.flight }
    var satellite: Int { inks.satellite }
    var text: Int { inks.text }

    /// Only the light Explore map overrides the saved palette.
    func trafficColors(lightExplore: Bool) -> (flight: Int, satellite: Int) {
        lightExplore ? (0xffd43b, 0x345e9d) : (flight, satellite)
    }
}

enum LightExploreInk {
    static let edge = 0x000000
    static let flightTitle = 0x253d55

    // Split the chosen 30% outline strength equally between width and opacity.
    static let strength: CGFloat = 0.30
    static let weight = strength.squareRoot()
}

extension Int {
    func ink(_ opacity: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((self >> 16) & 255) / 255,
                green: CGFloat((self >> 8) & 255) / 255,
                blue: CGFloat(self & 255) / 255, alpha: opacity)
    }
}
