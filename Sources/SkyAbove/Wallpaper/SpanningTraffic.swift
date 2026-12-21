import QuartzCore

/// Geometry and time samples shared by the clipped traffic layers. No image
/// or window is allocated for the full desktop rectangle.
struct SpanningTraffic {
    let layout: SpanLayout
    let frame: CGRect
    let map: Projection
    let screens: [CGRect]
    let focus: CGPoint

    init?(layout: SpanLayout, center: GeoPoint, span: Double) {
        self.layout = layout
        let anchor = layout.anchor
        // An unsupported polar screen must not break the seams between valid screens.
        let valid = layout.displays.map { layout.frame(for: $0) }.filter {
            Projection(spanning: center, anchor: anchor, viewport: $0, span: span) != nil
        }
        let bounds = valid.reduce(CGRect.null) { $0.union($1) }
        guard !valid.isEmpty, let projection = Projection(spanning: center, anchor: anchor,
                                                          viewport: bounds, span: span) else { return nil }
        frame = bounds
        map = projection
        screens = valid.map { $0.offsetBy(dx: -bounds.minX, dy: -bounds.minY) }
        focus = CGPoint(x: anchor.midX - bounds.minX, y: anchor.midY - bounds.minY)
    }

    @MainActor
    func alignLabels(on desktops: [Desktop]) {
        var obstacles = [focus.box(18)]
        for screen in desktops {
            let area = layout.frame(for: screen.display)
            for label in screen.visibleCityLabels {
                obstacles.append(label.offsetBy(dx: area.minX - frame.minX, dy: area.minY - frame.minY))
            }
        }
        for desktop in desktops { desktop.useSharedObstacles(obstacles, screens: screens) }
    }

    struct Sample {
        let markers: [Marker]
        let starts: [String: CGPoint]
    }

    @MainActor
    func sample(at date: Date, mediaTime: CFTimeInterval, desktops: [Desktop], previewIDs: Set<String>,
                settings: Preferences, animated: Bool, flights: [Flight], satellites: [Satellite],
                nextMap: Projection? = nil, focusedID: String? = nil, centering: Bool = false) -> Sample {
        // A newly loaded or uncovered screen must join the same interpolated
        // move as its neighbors, including corrections to a flight report.
        var starts = [String: CGPoint]()
        var continuing = previewIDs
        for desktop in desktops where !desktop.isCovered {
            continuing.formUnion(desktop.trackedIDs)
            if animated {
                desktop.collectPositions(at: mediaTime, into: &starts, focusedID: focusedID,
                                         cameraScale: nextMap?.pointsPerKM)
            }
        }
        let markers = Marker.samples(at: date, map: map, flights: settings.flights ? flights : [],
                                     satellites: settings.satellites ? satellites : [], animated: animated,
                                     units: settings.units, subscriptions: settings.activeSubscriptions,
                                     continuing: continuing, restoring: true, nextMap: nextMap,
                                     focusedID: focusedID, focus: focus, centering: centering,
                                     recoveryDates: animated ? desktops.first?.motion.recoveryDates(at: date, mediaTime: mediaTime) : nil)
        return Sample(markers: markers, starts: starts)
    }
}
