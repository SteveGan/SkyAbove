import Foundation

enum BasemapStyle: String, CaseIterable, Codable, Sendable {
    case explore, satellite, christmas

    var includesLabels: Bool { self == .explore }
    var isAbstract: Bool { self == .christmas }

    // Migrate each style independently so a retired style in one display
    // profile cannot invalidate the other profiles or their calibrations.
    init(from decoder: any Decoder) throws {
        let style = try decoder.singleValueContainer().decode(String.self)
        self = style == "driving" ? .explore : Self(rawValue: style) ?? .satellite
    }
}

struct Preferences: Codable, Equatable {
    static let key = "skyAbovePreferences"
    static let widthRange = 180.0...1_000.0
    var palette: Palette = .pacific
    var span = 640
    var units: DisplayUnits = .metric
    var mapStyle: BasemapStyle = .satellite
    var appearance: AppearanceMode = .system
    var wallpaperEnabled = true
    var flights = true
    var satellites = true
    var watchlistEnabled = true
    var labels = true
    var placeNames = true
    var automatic = false
    var fixedCenter = GeoPoint.seattle
    var cityName = "Seattle"
    var hasChosenLocation = false
    var subscriptions: [TrafficSubscription] = []
    private(set) var flightSubscriptionVersion = 1
    private(set) var pendingSatelliteIDs: Set<String> = []

    var activeSubscriptions: [TrafficSubscription] {
        watchlistEnabled ? subscriptions : []
    }

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key),
              var value = try? JSONDecoder().decode(Self.self, from: data),
              value.fixedCenter.isValid, widthRange.contains(Double(value.span)) else { return Self() }
        // Version 0 accepted airline ticket numbers. Persist the new spelling
        // and version together so later literal call signs survive every launch.
        if value.flightSubscriptionVersion == 0 {
            value.flightSubscriptionVersion = 1
            var seen = Set<String>()
            let migrated = value.subscriptions.map(\.migratedFromTicketNumber).filter { seen.insert($0.id).inserted }
            if migrated != value.subscriptions {
                value.subscriptions = migrated
                value.save(to: defaults)
            }
        }
        return value
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// Older versions could save just a number before the first catalog download.
    /// Convert it once, never passing a catalog number to the live matcher.
    mutating func resolveSatelliteNames(in catalog: [Satellite]) {
        guard !pendingSatelliteIDs.isEmpty else { return }
        var seen = Set(subscriptions.map(\.id))
        for satellite in catalog where pendingSatelliteIDs.contains(satellite.id) {
            guard let item = TrafficSubscription(kind: .satellite, value: satellite.label) else { continue }
            pendingSatelliteIDs.remove(satellite.id)
            if seen.insert(item.id).inserted { subscriptions.append(item) }
            if pendingSatelliteIDs.isEmpty { break }
        }
    }
}

extension Preferences {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Keep existing traffic colors now that the palette picker is retired.
        palette = (try? values.decode(Palette.self, forKey: .palette)) ?? .pacific
        span = try values.decode(Int.self, forKey: .span)
        mapStyle = (try? values.decode(BasemapStyle.self, forKey: .mapStyle)) ?? .satellite
        units = (try? values.decode(DisplayUnits.self, forKey: .units)) ?? .metric
        appearance = (try? values.decode(AppearanceMode.self, forKey: .appearance)) ?? .system
        wallpaperEnabled = (try? values.decode(Bool.self, forKey: .wallpaperEnabled)) ?? true
        flights = try values.decode(Bool.self, forKey: .flights)
        satellites = try values.decode(Bool.self, forKey: .satellites)
        watchlistEnabled = (try? values.decode(Bool.self, forKey: .watchlistEnabled)) ?? true
        labels = try values.decode(Bool.self, forKey: .labels)
        placeNames = try values.decode(Bool.self, forKey: .placeNames)
        automatic = try values.decode(Bool.self, forKey: .automatic)
        fixedCenter = try values.decode(GeoPoint.self, forKey: .fixedCenter)
        cityName = try values.decode(String.self, forKey: .cityName)
        hasChosenLocation = try values.decode(Bool.self, forKey: .hasChosenLocation)
        flightSubscriptionVersion = try values.decodeIfPresent(Int.self, forKey: .flightSubscriptionVersion) ?? 0
        pendingSatelliteIDs = (try? values.decode(Set<String>.self, forKey: .pendingSatelliteIDs)) ?? []

        // Skip obsolete or damaged entries independently, keeping the first
        // spelling if several entries resolve to the same call sign or name.
        if var saved = try? values.nestedUnkeyedContainer(forKey: .subscriptions) {
            var seen: Set<String> = []
            while !saved.isAtEnd, let entry = try? saved.superDecoder() {
                if let item = try? TrafficSubscription(from: entry) {
                    if seen.insert(item.id).inserted { subscriptions.append(item) }
                } else if let id = try? TrafficSubscription.legacySatelliteID(from: entry) {
                    pendingSatelliteIDs.insert(id)
                }
            }
        }
    }
}
