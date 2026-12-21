import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Reproducible rendering check with a public city, independent of system
/// location authorization, saved settings, wallpaper and menu bar.
@MainActor
enum Snapshot {
    enum Failure: Error { case arguments, unsupportedRegion, mapUnavailable, write }

    static func run(arguments: [String]) async throws {
        let mapOnly = arguments.contains("--map-only")
        let styles = BasemapStyle.allCases.filter { arguments.contains("--" + $0.rawValue) }
        guard styles.count <= 1 else { throw Failure.arguments }
        let style = styles.first ?? .satellite
        let arguments = arguments.filter { $0 != "--map-only" && $0 != "--" + style.rawValue }
        guard let path = arguments.first, arguments.count <= 5, !arguments.contains(where: { $0.hasPrefix("--") })
        else { throw Failure.arguments }
        var center = GeoPoint.seattle
        var span = 640.0
        if arguments.count > 1 {
            guard arguments.count >= 3, let latitude = Double(arguments[1]),
                  let longitude = Double(arguments[2]) else { throw Failure.arguments }
            center = GeoPoint(latitude: latitude, longitude: longitude)
            if arguments.count >= 4 {
                guard let width = Double(arguments[3]) else { throw Failure.arguments }
                span = width
            }
        }
        guard center.isValid, (100...1500).contains(span) else { throw Failure.arguments }
        let palette = arguments.count > 4 ? Palette(rawValue: arguments[4]) ?? .pacific : .pacific
        let atlas = try MapData()
        let size = CGSize(width: 1728, height: 1080)
        guard let map = Projection(mercatorCenter: center, size: size, span: span) else {
            throw Failure.unsupportedRegion
        }
        let dark = AppearanceMode.system.isDark(system: NSApp.effectiveAppearance)
        let appearance = MapAppearance(style, dark: dark)
        let start = ContinuousClock.now
        guard let image = try await AppleImagery().image(for: map, style: appearance, scale: 1, allowNetwork: true)
        else { throw Failure.mapUnavailable }
        let painter = MapPainter(map: map, palette: palette, placeNames: true)
        let artwork = try await painter.render(atlas: atlas, scale: 1, imagery: image, appearance: appearance)
        print("Background (\(style.rawValue)) rendered in \(start.duration(to: .now))")
        let layers = MapLayers()
        layers.setDarkMode(dark)
        layers.setMap(artwork)
        if style == .christmas { layers.setBokeh(animated: false) }
        let root = layers.layer
        if !mapOnly {
            let traffic = TrafficLayer(parent: root, scale: 1, palette: palette, cityLabels: artwork.cityLabels,
                                       lightExplore: artwork.lightExplore, labelMode: .automatic, style: style, span: span)
            let service = SatelliteService()
            let aircraft = FlightService()
            let all: [Satellite]
            let flights: [Flight]
            do { all = try await service.fetch() } catch { print("Orbits unavailable", error); all = [] }
            do { flights = try await aircraft.fetch(center: center, radiusKilometers: map.radius) }
            catch { print("Aircraft unavailable", error); flights = [] }
            let date = Date.now
            let nearby = Satellite.nearby(in: all, center: center, radiusKM: map.radius + 150, at: date)
            let markers = Marker.samples(at: date, map: map, flights: flights, satellites: nearby)
            traffic.update(markers, labels: !style.isAbstract, fadeChanges: false)
            print("Aircraft reports \(flights.count), satellite catalog \(all.count). In frame: \(markers.filter { $0.kind == .aircraft }.count) planes, \(markers.filter { $0.kind == .satellite }.count) satellites.")
        }
        guard let png = Canvas.image(size: size, scale: 1, opaque: true, draw: { root.render(in: $0) }),
              let output = CGImageDestinationCreateWithURL(URL(filePath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure.write }
        CGImageDestinationAddImage(output, png, nil)
        guard CGImageDestinationFinalize(output) else { throw Failure.write }
    }
}
