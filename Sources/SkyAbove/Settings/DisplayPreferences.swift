import Foundation

enum DisplayMode: String, CaseIterable, Codable {
    case independent, span
}

/// Only copy map-specific fields into each profile. In particular, automatic
/// location fixes stay in memory and subscriptions are shared across screens.
struct DisplayPreferences: Codable, Equatable {
    struct Profile: Codable, Equatable {
        var fixedCenter: GeoPoint
        var cityName: String
        var automatic: Bool
        var hasChosenLocation: Bool
        var span: Int
        var mapStyle: BasemapStyle
        var placeNames: Bool
        var flights: Bool
        var satellites: Bool

        init(_ settings: Preferences) {
            fixedCenter = settings.fixedCenter
            cityName = settings.cityName
            automatic = settings.automatic
            hasChosenLocation = settings.hasChosenLocation
            span = settings.span
            mapStyle = settings.mapStyle
            placeNames = settings.placeNames
            flights = settings.flights
            satellites = settings.satellites
        }

        func applying(to base: Preferences) -> Preferences {
            var result = base
            result.fixedCenter = fixedCenter
            result.cityName = cityName
            result.automatic = automatic
            result.hasChosenLocation = hasChosenLocation
            result.span = span
            result.mapStyle = mapStyle
            result.placeNames = placeNames
            result.flights = flights
            result.satellites = satellites
            return result
        }
    }

    private static let key = "skyAboveDisplays"
    private static let shared = "span"
    var mode = DisplayMode.independent
    var anchor: String?
    var profiles = [String: Profile]()
    // Keep millimeters in the panel's unrotated orientation. These belong to
    // the hardware even when all screens use the same map profile.
    private var calibratedSizes: [String: CGSize]?

    static func isValidSize(_ size: CGSize) -> Bool {
        let millimeters: ClosedRange<CGFloat> = 10...10_000
        return millimeters.contains(size.width) && millimeters.contains(size.height) &&
            max(size.width, size.height) <= 8 * min(size.width, size.height)
    }

    func calibratedSize(for display: DisplayInfo) -> CGSize? {
        guard let size = calibratedSizes?[display.id], Self.isValidSize(size) else { return nil }
        return Self.adjustForRotation(size, display: display)
    }

    mutating func setCalibratedSize(_ size: CGSize?, for display: DisplayInfo) {
        var sizes = calibratedSizes ?? [:]
        if let size {
            guard Self.isValidSize(size) else { return }
            sizes[display.id] = Self.adjustForRotation(size, display: display)
        } else {
            sizes.removeValue(forKey: display.id)
        }
        calibratedSizes = sizes.isEmpty ? nil : sizes
    }

    private static func adjustForRotation(_ size: CGSize, display: DisplayInfo) -> CGSize {
        display.isRotated ? CGSize(width: size.height, height: size.width) : size
    }

    func key(for displayID: String) -> String {
        mode == .span ? Self.shared : displayID
    }

    func settings(for displayID: String, base: Preferences) -> Preferences {
        profiles[key(for: displayID)]?.applying(to: base) ?? base
    }

    // Seed every screen before the first edit, including screens that never
    // receive panel focus. A later mode switch must not overwrite their maps.
    mutating func prepare(_ screens: [DisplayInfo], using base: Preferences) {
        for screen in screens where profiles[screen.id] == nil {
            profiles[screen.id] = Profile(base)
        }
        if mode == .span && profiles[Self.shared] == nil { profiles[Self.shared] = Profile(base) }
    }

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key),
              var saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        saved.profiles = saved.profiles.filter {
            $0.value.fixedCenter.isValid && Preferences.widthRange.contains(Double($0.value.span))
        }
        return saved
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
