import AppKit

enum AppearanceMode: String, CaseIterable, Codable, Sendable {
    case light, dark, system

    func isDark(system: NSAppearance?) -> Bool {
        switch self {
        case .light: false
        case .dark: true
        case .system: system?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
    }
}
