import AppKit
import Network
import Observation
import ServiceManagement

@MainActor
@Observable
final class AppModel {
    let atlas: MapData
    @ObservationIgnored weak var preview: PreviewOverlay.Viewport?
    private let location: LocationSource
    private let locationWait: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var locationWaitTask: Task<Void, Never>?
    private let sampleDate: @MainActor () -> Date
    private let aircraft: FlightService
    private let orbits: SatelliteService
    private let defaults: UserDefaults
    private let makeDesktops: (@MainActor () -> [Desktop])?
    @ObservationIgnored private var desktops: [Desktop] = []
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var spanning: SpanningTraffic?
    @ObservationIgnored private var flightRegions = [TrackingArea]()
    @ObservationIgnored private var satelliteRegions = [TrackingArea]()
    private var sessions = [String: FollowSession]()
    private(set) var followChoices = [FollowTarget]()
    var followTarget: FollowTarget? { sessions[profileKey]?.target }
    var followSessionID: ObjectIdentifier? { sessions[profileKey].map(ObjectIdentifier.init) }
    var followLost: Bool { sessions[profileKey]?.lost == true }
    @ObservationIgnored private var flightReports = FollowFlightReports()
    private var flights: [Flight] { flightReports.following }
    @ObservationIgnored private var satellites: [Satellite] = []
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var flightTask: Task<Void, Never>?
    @ObservationIgnored private var satelliteTask: Task<Void, Never>?
    @ObservationIgnored private var animationTask: Task<Void, Never>?
    @ObservationIgnored private var transitionTask: Task<Void, Never>?
    private let hoverSampler = HoverSampler()
    private(set) var panelVisible = false
    private let mapRetryWait: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var mapRetries = [Desktop: (failures: Int, task: Task<Void, Never>)]()
    @ObservationIgnored private var sleeping = false

    private var base: Preferences
    private var maps: DisplayPreferences
    private(set) var displays: [DisplayInfo]
    private var editingID: String?
    var settings: Preferences {
        get { maps.settings(for: selectedDisplayID, base: base) }
        set {
            let previous = settings
            guard newValue != previous else { return }
            base = newValue
            maps.profiles[profileKey] = DisplayPreferences.Profile(newValue)
            maps.save(to: defaults)
            apply(previous: previous)
        }
    }
    private var pendingWidth: Double?
    private(set) var isDark: Bool
    private var fix: GeoPoint?
    private var fixName = "Current location"
    private var locationMessage: String?
    var hasLocationFix: Bool { followTarget == nil && settings.automatic && fix != nil }
    var center: GeoPoint { sessions[profileKey]?.camera.center ?? center(for: settings) }
    var locationName: String { hasLocationFix ? fixName : settings.cityName }
    var locationNote: String? { followsLocation ? locationMessage : nil }
    private(set) var mapError: String?
    private(set) var loadingMap = false
    private(set) var canRetryImagery = false
    private(set) var flightNote: String?
    private(set) var satelliteNote: String?
    private(set) var flightCount = 0
    private(set) var satelliteCount = 0
    private var previewSnapshot: Desktop.Snapshot?
    private var previewDisplayID: String?
    var previewMap: MapArtwork? { previewSnapshot?.artwork }
    private(set) var previewWaiting = false
    private(set) var previewIsPlaceholder = false
    var previewMotion: MapMotion? {
        guard desktops.indices.contains(selectedIndex) else { return nil }
        let motion = desktops[selectedIndex].mapMotion
        return motion?.coversView == true ? motion : nil
    }
    private var online: Bool?
    private(set) var atLogin = false
    private(set) var loginNote: String?
    private var locating = false
    private var pendingFollows = Set<String>()
    @ObservationIgnored private var wantsLocation = false
    private var followsLocation: Bool { mapCenterMode == .current }
    var waitingForLocation: Bool { followsLocation && locating }

    var mapCenterMode: MapCenterMode {
        if followTarget != nil { return .follow }
        return settings.automatic || pendingFollows.contains(profileKey) ? .current : .fixed
    }

    init(atlas: MapData, defaults: UserDefaults = .standard,
         aircraft: FlightService = FlightService(), orbits: SatelliteService = SatelliteService(),
         location: LocationSource = LocationSource(),
         makeDesktops: (@MainActor () -> [Desktop])? = nil,
         mapRetryWait: @escaping @MainActor (Duration) async throws -> Void = {
             try await Task.sleep(for: $0, tolerance: .milliseconds(50))
         },
         locationWait: @escaping @MainActor (Duration) async throws -> Void = {
             try await Task.sleep(for: $0, tolerance: .milliseconds(50))
         }, sampleDate: @escaping @MainActor () -> Date = { .now }) {
        self.sampleDate = sampleDate
        self.atlas = atlas
        self.location = location
        self.locationWait = locationWait
        self.mapRetryWait = mapRetryWait
        self.defaults = defaults
        self.aircraft = aircraft
        self.orbits = orbits
        self.makeDesktops = makeDesktops
        let saved = Preferences.load(from: defaults)
        base = saved
        maps = DisplayPreferences.load(from: defaults)
        displays = makeDesktops == nil ? DisplayInfo.current : []
        isDark = saved.appearance.isDark(system: NSApp?.effectiveAppearance)
        maps.prepare(displays, using: saved)
        location.onChange = { [weak self] update in self?.located(update) }
    }

    func start() {
        refreshLoginStatus()
        connectionTask = Task { [weak self] in
            for await path in NWPathMonitor() {
                guard !Task.isCancelled, let self else { return }
                setOnline(path.status == .satisfied)
            }
        }
        // The wallpaper follows the system even while the settings window is closed.
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.settings.appearance == .system else { return }
                self.updateAppearance()
                self.refreshExploreAppearance()
            }
        }
        startWallpaper()
    }

    private func startWallpaper() {
        guard settings.wallpaperEnabled else { return }
        resetScreens()
    }

    private var profileKey: String { maps.key(for: selectedDisplayID) }
    private var selectedIndex: Int { displays.firstIndex { $0.id == selectedDisplayID } ?? 0 }

    var displayMode: DisplayMode {
        get { maps.mode }
        set {
            guard newValue != maps.mode, displays.count > 1 else { return }
            let seed = settings
            if newValue == .span, maps.anchor == nil { maps.anchor = selectedDisplayID }
            maps.mode = newValue
            maps.prepare(displays, using: seed)
            changeDisplay(reproject: true)
        }
    }

    var selectedDisplayID: String {
        get {
            let requested = maps.mode == .span ? maps.anchor : editingID
            if let requested, displays.contains(where: { $0.id == requested }) { return requested }
            return displays.first?.id ?? "default"
        }
        set {
            guard newValue != selectedDisplayID, displays.contains(where: { $0.id == newValue }) else { return }
            if maps.mode == .span { maps.anchor = newValue }
            else { editingID = newValue }
            changeDisplay(reproject: maps.mode == .span)
        }
    }

    func selectDisplay(for screen: NSScreen) {
        guard displayMode == .independent,
              let display = displays.first(where: { $0.frame == screen.frame }) else { return }
        selectedDisplayID = display.id
    }

    func calibratedSize(for display: DisplayInfo) -> CGSize? {
        maps.calibratedSize(for: display)
    }

    var spanLayout: SpanLayout? {
        guard displayMode == .span, displays.count > 1 else { return nil }
        let sizes = displays.reduce(into: [String: CGSize]()) {
            $0[$1.id] = calibratedSize(for: $1) ?? $1.physicalSize
        }
        return SpanLayout(displays: displays, anchor: displays[selectedIndex].frame, sizes: sizes)
    }

    func setCalibratedSizes(_ sizes: [String: CGSize]) {
        guard sizes.values.allSatisfy(DisplayPreferences.isValidSize) else { return }
        var updated = maps
        for display in displays {
            updated.setCalibratedSize(sizes[display.id], for: display)
        }
        guard updated != maps else { return }
        maps = updated
        maps.save(to: defaults)
        guard displayMode == .span, displays.count > 1 else { return }
        guard settings.wallpaperEnabled else {
            previewSnapshot = nil
            return
        }
        renderMaps()
        visibilityChanged()
    }

    private func changeDisplay(reproject: Bool) {
        pendingWidth = nil
        maps.save(to: defaults)
        preview?.retireTraffic()
        followChoices = []
        flightCount = 0
        satelliteCount = 0
        guard settings.wallpaperEnabled else {
            previewSnapshot = nil
            return
        }
        if reproject {
            syncLocation()
            renderMaps()
        } else {
            updateMapStatus()
        }
        visibilityChanged()
    }

    func resetScreens() {
        stopTransitionMonitoring()
        let oldSelection = selectedDisplayID
        let saved = settings
        pendingWidth = nil
        if makeDesktops == nil { displays = DisplayInfo.current }
        guard saved.wallpaperEnabled else {
            maps.prepare(displays, using: saved)
            maps.save(to: defaults)
            if oldSelection != selectedDisplayID { previewSnapshot = nil }
            return
        }
        var snapshots = [String: Desktop.Snapshot]()
        if let previewDisplayID { snapshots[previewDisplayID] = previewSnapshot }
        let previous = desktops
        for desktop in previous {
            if let snapshot = desktop.displayedSnapshot { snapshots[desktop.display.id] = snapshot }
        }
        cancelMapRetries()
        if let makeDesktops {
            desktops = makeDesktops()
            displays = desktops.map(\.display)
        } else {
            desktops = displays.map { display in
                if let existing = previous.first(where: { $0.display == display }) { return existing }
                let desktop = Desktop(display: display)
                desktop.window.delegate = desktop
                return desktop
            }
        }
        let retired = previous.filter { old in !desktops.contains { $0 === old } }
        for desktop in retired { desktop.visibilityChanged = nil }
        maps.prepare(displays, using: saved)
        maps.save(to: defaults)
        for desktop in desktops {
            desktop.visibilityChanged = { [weak self, weak desktop] in
                guard let desktop else { return }
                self?.visibilityChanged(revealed: desktop.isCovered ? [] : [desktop])
            }
        }
        updateAppearance()
        syncLocation()
        renderMaps(restoring: snapshots)
        // Order replacement windows in with their last image before retiring
        // the originals. Unchanged displays keep their in-flight request.
        for old in retired {
            desktops.first { $0.display.id == old.display.id }?.continueTransition(from: old)
            old.close()
        }
        restartTracking()
    }

    func setPanelVisible(_ visible: Bool) {
        guard visible != panelVisible else { return }
        panelVisible = visible
        preview?.suspended = !visible
        preview?.syncMap(self)
        if !visible {
            preview?.clearTraffic()
            followChoices = []
        }
        let revealed = visible && desktops.indices.contains(selectedIndex) ? [desktops[selectedIndex]] : []
        visibilityChanged(revealed: revealed)
    }

    // Space switches and unlock can occur without an occlusion change.
    func desktopDidReturn() {
        guard settings.wallpaperEnabled, !sleeping else { return }
        for desktop in desktops { desktop.recheckVisibility() }
        let revealed = desktops.enumerated().compactMap { index, desktop in
            !desktop.isCovered || (panelVisible && index == selectedIndex) ? desktop : nil
        }
        visibilityChanged(revealed: revealed)
    }

    private var hasLiveSurface: Bool {
        (panelVisible && desktops.indices.contains(selectedIndex) && desktops[selectedIndex].artwork != nil) ||
            desktops.contains { $0.artwork != nil && !$0.isCovered }
    }

    private func visibilityChanged(revealed: [Desktop] = []) {
        guard settings.wallpaperEnabled else { return }
        // Recenter a moving target before retrying, even after a long absence.
        if hasLiveSurface { draw(animated: motionEnabled) }
        retryMissingMaps(revealed)
        updateTracking()
    }

    func stop() {
        connectionTask?.cancel()
        connectionTask = nil
        appearanceObservation = nil
        stopWallpaper()
        previewSnapshot = nil
        preview?.display(nil)
    }

    private func stopWallpaper() {
        cancelMapRetries()
        spanning = nil
        sessions.removeAll()
        cancelTracking()
        clearTraffic()
        stopFollowing()
        desktops.forEach { $0.close() }
        desktops = []
        previewWaiting = false
        previewIsPlaceholder = false
        loadingMap = false
        canRetryImagery = false
        mapError = nil
        preview?.clearTraffic()
    }

    private func clearTraffic() {
        followChoices = []
        flightReports = .init()
        satellites = []
        flightNote = nil
        satelliteNote = nil
        flightCount = 0
        satelliteCount = 0
    }

    func subscription(for kind: TrafficSubscription.Kind, value: String, isRegex: Bool = false) -> TrafficSubscription? {
        TrafficSubscription(kind: kind, value: value, isRegex: isRegex)
    }

    func savedSubscriptions(for kind: TrafficSubscription.Kind) -> [TrafficSubscription] {
        settings.subscriptions.filter { $0.kind == kind }
    }

    func savedSubscription(matching item: TrafficSubscription) -> TrafficSubscription? {
        settings.subscriptions.first { $0.matches(item) }
    }

    func addSubscription(_ item: TrafficSubscription) {
        guard savedSubscription(matching: item) == nil else { return }
        settings.subscriptions.insert(item, at: 0)
    }

    func toggleSubscriptionVisibility(_ saved: TrafficSubscription) {
        guard let index = settings.subscriptions.firstIndex(where: { $0.matches(saved) }) else { return }
        settings.subscriptions[index].isHidden.toggle()
    }

    func removeSubscription(_ saved: TrafficSubscription) {
        settings.subscriptions.removeAll { $0.id == saved.id }
    }

    func setOnline(_ connected: Bool) {
        guard online != connected else { return }
        let firstReport = online == nil
        online = connected
        guard settings.wallpaperEnabled else { return }
        if !connected { clearTraffic() }
        // The initial map can already be loading when the first path arrives.
        if !firstReport || !connected { updateMapRequests() }
        restartTracking()
    }

    func motionPreferencesChanged() {
        animationTask?.cancel()
        animationTask = nil
        draw(animated: motionEnabled)
        updateAnimation()
    }

    func setSleeping(_ value: Bool) {
        guard value != sleeping else {
            if !value { desktopDidReturn() }
            return
        }
        sleeping = value
        guard settings.wallpaperEnabled else { return }
        if wantsLocation {
            if sleeping {
                endLocationWait()
                location.follow(false)
            } else {
                location.follow(true)
            }
        }
        if !sleeping {
            for desktop in desktops { desktop.recheckVisibility() }
        }
        updateMapRequests()
        restartTracking()
    }

    func followPreview(at point: CGPoint) {
        guard let id = preview?.markerID(at: point),
              let target = followChoices.first(where: { $0.id == id }) else { return }
        follow(target)
    }

    func follow(_ target: FollowTarget) {
        try? followCandidate(.visible(target))
    }

    var followSearch: FollowSearch {
        FollowSearch(aircraft: aircraft, orbits: orbits, reports: flightReports.visible(following: followTarget), date: sampleDate(),
                     online: trackingEnabled, flightsEnabled: settings.flights, satellitesEnabled: settings.satellites)
    }

    func watchlistMatches(_ item: TrafficSubscription) async throws -> [FollowCandidate] {
        try await followSearch.matches(item)
    }

    func followCandidate(_ candidate: FollowCandidate) throws {
        let target = candidate.target
        let search = followSearch
        try search.check(target.kind)
        var reports = flights
        var objects = satellites
        switch candidate {
        case .visible:
            guard followChoices.contains(target) else { throw FollowSearch.Failure.expired }
        case .flight(let flight):
            reports = FollowSearch.merging([flight], into: reports)
        case .satellite(let satellite):
            if let index = objects.firstIndex(where: { $0.id == satellite.id }) {
                if objects[index].epoch < satellite.epoch { objects[index] = satellite }
            } else {
                objects.append(satellite)
            }
        }
        guard let camera = target.sample(at: search.date, animated: motionEnabled,
                                         flights: reports, satellites: objects) else {
            throw FollowSearch.Failure.expired
        }
        guard displays.indices.contains(selectedIndex),
              Projection(mercatorCenter: camera.center, size: displays[selectedIndex].frame.size,
                         span: Double(settings.span)) != nil else { throw FollowSearch.Failure.unsupported }

        // Publish the first position with the session. The first draw runs
        // synchronously, before the new area's feeds have a chance to load.
        if target.kind == .aircraft, let flight = reports.first(where: { $0.id == target.rawID }) {
            flightReports.acceptTarget(flight)
        }
        satellites = objects
        // The repeatable Christmas texture can pan from an existing visible
        // object without waiting for a new map image or replacing the icons.
        var origin: GeoPoint?
        if motionEnabled, settings.mapStyle == .christmas, followTarget?.id != target.id,
           followChoices.contains(target), desktops.indices.contains(selectedIndex),
           desktops[selectedIndex].artwork?.style == .christmas {
            origin = sessions[profileKey]?.camera.stopped(at: search.date).center ?? center
        }
        sessions[profileKey] = FollowSession(target: target, camera: camera, enteringFrom: origin)
        pendingFollows.remove(profileKey)
        syncLocation()
        renderMaps()
        visibilityChanged()
    }

    func stopFollow() {
        guard sessions.removeValue(forKey: profileKey) != nil else { return }
        syncLocation()
        renderMaps()
        visibilityChanged()
    }

    func choose(point: GeoPoint, name: String) {
        guard point.isValid else { return }
        // Switch directly to the chosen point without reactivating a saved
        // automatic location or loading the previous map in between.
        let returning = sessions.removeValue(forKey: profileKey) != nil
        let areaChanged = settings.automatic || settings.fixedCenter != point
        pendingFollows.remove(profileKey)
        var copy = settings
        copy.automatic = false
        copy.fixedCenter = point
        copy.cityName = name
        copy.hasChosenLocation = true
        settings = copy
        syncLocation()
        if returning && !areaChanged {
            renderMaps()
            visibilityChanged()
        }
    }

    private func center(for preferences: Preferences) -> GeoPoint {
        if preferences.automatic, let fix { return fix }
        return preferences.fixedCenter
    }

    func requestLocation() {
        guard settings.wallpaperEnabled else { return }
        NSApp.activate()
        startFollowing()
    }

    func startFollowing() {
        guard settings.wallpaperEnabled else { return }
        stopFollow()
        if !settings.automatic {
            pendingFollows.insert(profileKey)
            if let fix {
                applyFix(fix)
                return
            }
        }
        syncLocation(retry: locationMessage != nil)
    }

    private var activeKeys: Set<String> {
        if displays.isEmpty { return [profileKey] }
        return Set(displays.map { maps.key(for: $0.id) })
    }

    // One Core Location session serves every requesting screen. A delayed
    // permission response belongs to the profiles that actually requested it.
    private func syncLocation(retry: Bool = false) {
        let keys = activeKeys
        pendingFollows.formIntersection(keys)
        // A target temporarily replaces this profile's saved location. Other
        // displays can still need the shared Core Location session.
        let needed = settings.wallpaperEnabled && keys.contains { key in
            sessions[key] == nil && (pendingFollows.contains(key) ||
                (maps.profiles[key]?.automatic ?? settings.automatic))
        }
        guard needed else {
            if wantsLocation || fix != nil || locationMessage != nil { stopFollowing() }
            return
        }
        guard !wantsLocation || retry else { return }
        wantsLocation = true
        if !sleeping { location.follow(true) }
    }

    private func beginLocationWait() {
        locationMessage = nil
        if location.awaitingPermission { clearFix() }
        guard !locating else { return }
        locating = true
        locationWaitTask = Task { [weak self, locationWait] in
            do { try await locationWait(.seconds(10)) }
            catch { return }
            guard !Task.isCancelled, let self, locating else { return }
            // Only the busy state expires. A later fix will still move the map.
            locating = false
            locationMessage = location.awaitingPermission
                ? "Allow location access in the macOS prompt or choose a city."
                : missingLocationNote
        }
    }

    private var missingLocationNote: String {
        fix != nil ? "Showing the last known location. Check Wi-Fi while SkyAbove keeps trying." :
            "SkyAbove is still looking for this Mac. Check Wi-Fi or choose a city."
    }

    private func endLocationWait() {
        locationWaitTask?.cancel()
        locationWaitTask = nil
        locating = false
    }

    private func stopFollowing() {
        wantsLocation = false
        endLocationWait()
        location.follow(false)
        pendingFollows.removeAll()
        fix = nil
        locationMessage = nil
    }

    private func clearFix() {
        guard fix != nil else { return }
        fix = nil
        renderMaps()
        visibilityChanged()
    }

    func located(_ update: LocationSource.Update) {
        guard settings.wallpaperEnabled, !sleeping else { return }
        switch update {
        case .locating:
            beginLocationWait()
        case .unavailable:
            endLocationWait()
            locationMessage = missingLocationNote
        case .denied:
            endLocationWait()
            locationMessage = "Allow SkyAbove in System Settings → Privacy & Security → Location Services, or choose a city."
            clearFix()
        case .fix(let point):
            endLocationWait()
            locationMessage = nil
            if let fix, fix.distance(to: point) <= 2, pendingFollows.isEmpty { return }
            applyFix(point)
        }
    }

    private func applyFix(_ point: GeoPoint) {
        if !wantsLocation { pendingFollows.insert(profileKey) }
        for key in pendingFollows {
            var profile = maps.profiles[key] ?? DisplayPreferences.Profile(settings)
            profile.automatic = true
            profile.hasChosenLocation = true
            maps.profiles[key] = profile
        }
        if !pendingFollows.isEmpty {
            maps.save(to: defaults)
            settings.save(to: defaults)
            pendingFollows.removeAll()
        }
        fix = point
        let nearby = atlas.cities.lazy.map { ($0.name, point.distance(to: $0.position)) }.min { $0.1 < $1.1 }
        fixName = if let nearby, nearby.1 <= 80 { "Near \(nearby.0)" } else { "Current location" }
        renderMaps()
        visibilityChanged()
    }

    // Wait for slider release before reloading a map.
    var mapWidth: Double {
        get { pendingWidth ?? Double(settings.span) }
        set {
            if pendingWidth != nil { pendingWidth = newValue }
            else { settings.span = Int(newValue.rounded()) }
        }
    }

    func editMapWidth(_ editing: Bool) {
        if editing {
            pendingWidth = Double(settings.span)
        } else if let pendingWidth {
            self.pendingWidth = nil
            mapWidth = pendingWidth
        }
    }

    private func apply(previous: Preferences) {
        guard settings != previous else { return }
        settings.save(to: defaults)
        let appearanceChanged = previous.appearance != settings.appearance
        if appearanceChanged { updateAppearance() }
        if previous.wallpaperEnabled != settings.wallpaperEnabled {
            if settings.wallpaperEnabled { startWallpaper() }
            else { stopWallpaper() }
            return
        }
        let areaChanged = previous.span != settings.span || previous.fixedCenter != settings.fixedCenter ||
            previous.automatic != settings.automatic
        guard settings.wallpaperEnabled else {
            if areaChanged { previewSnapshot = nil }
            return
        }
        if previous.automatic != settings.automatic { syncLocation() }
        if areaChanged || previous.mapStyle != settings.mapStyle ||
            previous.palette != settings.palette || previous.placeNames != settings.placeNames {
            renderMaps()
        } else if appearanceChanged {
            refreshExploreAppearance()
        }
        if areaChanged || previous.flights != settings.flights || previous.satellites != settings.satellites {
            draw(animated: motionEnabled)
            updateTracking()
        } else if previous.activeSubscriptions != settings.activeSubscriptions || previous.labels != settings.labels ||
                    previous.units != settings.units {
            draw(animated: motionEnabled)
        }
    }

    private func updateAppearance() {
        isDark = settings.appearance.isDark(system: NSApp?.effectiveAppearance)
        desktops.forEach { $0.setDarkMode(isDark) }
    }

    private func refreshExploreAppearance() {
        guard canLoadMap, desktops.contains(where: { $0.requestedAppearance?.base == .explore }) else { return }
        renderMaps()
    }

    private func updateMapRequests() {
        // Each desktop compares its own request, including Explore appearance.
        renderMaps()
    }

    func retryImagery() {
        retryMissingMaps(desktops)
    }

    private func retryMissingMaps(_ candidates: [Desktop]) {
        guard canLoadMap else { return }
        let failed = candidates.filter { $0.mapState == .unavailable }
        guard !failed.isEmpty else { return }
        for desktop in failed {
            loadMap(on: desktop, previousFailures: mapRetries[desktop]?.failures ?? 0)
        }
        updateMapStatus()
    }

    private func cancelMapRetries() {
        for retry in mapRetries.values { retry.task.cancel() }
        mapRetries.removeAll()
    }

    // A moving map on another display can still be loading when this timer fires.
    // Each failed display owns its deadline and only retries its own request.
    private func scheduleMapRetry(on desktop: Desktop, failures: Int) {
        let delays: [Duration] = [.seconds(2), .seconds(5), .seconds(10), .seconds(30)]
        let delay = delays[min(failures - 1, delays.count - 1)]
        let task = Task { [weak self, weak desktop, mapRetryWait] in
            do { try await mapRetryWait(delay) }
            catch { return }
            guard !Task.isCancelled, let self, let desktop else { return }
            mapRetries.removeValue(forKey: desktop)
            guard canLoadMap, desktop.mapState == .unavailable else { return }
            loadMap(on: desktop, previousFailures: failures)
            updateMapStatus()
        }
        mapRetries[desktop] = (failures, task)
    }

    private func renderMaps(restoring snapshots: [String: Desktop.Snapshot] = [:]) {
        stopTransitionMonitoring()
        let layout = spanLayout
        spanning = layout.flatMap { SpanningTraffic(layout: $0, center: center, span: Double(settings.span)) }
        for desktop in desktops {
            loadMap(on: desktop, restoring: snapshots[desktop.display.id])
        }
        updateMapStatus()
    }

    private func loadMap(on desktop: Desktop, restoring saved: Desktop.Snapshot? = nil,
                         previousFailures: Int = 0) {
        mapRetries.removeValue(forKey: desktop)?.task.cancel()
        let id = desktop.display.id
        let preferences = maps.settings(for: id, base: base)
        let session = sessions[maps.key(for: id)]
        var appearance = MapAppearance(preferences.mapStyle, dark: isDark)
        if !canLoadMap, preferences.mapStyle == .explore,
           let previous = desktop.requestedAppearance ?? saved?.viewport.style, previous.base == .explore {
            appearance = previous
        }
        desktop.reload(atlas: atlas, center: session?.camera.center ?? center(for: preferences), settings: preferences,
                       appearance: appearance, allowNetwork: canLoadMap, restoring: saved, layout: spanning?.layout ?? spanLayout,
                       canvas: spanning?.frame, following: session?.target.kind) { [weak self, weak desktop] in
            guard let self, let desktop else { return }
            if desktop.mapState == .unavailable, canLoadMap {
                scheduleMapRetry(on: desktop, failures: previousFailures + 1)
            }
            updateMapStatus()
            draw(animated: motionEnabled)
            updateTracking()
        }
    }

    private func updateMapStatus() {
        let desktop = desktops.indices.contains(selectedIndex) ? desktops[selectedIndex] : nil
        // Keep the preview the user was looking at until the selected screen
        // is ready. A different screen's placeholder would add an extra cut.
        let selected = desktop?.snapshot ?? previewSnapshot ?? desktop?.displayedSnapshot
        let placeholder = selected != nil && desktop?.snapshot == nil
        let wasWaiting = previewWaiting
        previewWaiting = placeholder || desktop?.waitingForMap == true
        let changed = previewMap?.id != selected?.artwork.id || previewIsPlaceholder != placeholder
        if changed {
            let replacingBuffer = followTarget != nil && previewMap != nil && selected != nil && !placeholder
            if previewMap?.id != selected?.artwork.id { previewDisplayID = desktop?.display.id }
            previewSnapshot = selected
            previewIsPlaceholder = placeholder
            if !replacingBuffer {
                preview?.retireTraffic()
                followChoices = []
                flightCount = 0
                satelliteCount = 0
            }
        }
        // Apply the geometry before draw() delivers markers for this frame.
        // SwiftUI may not have called updateNSView yet.
        if changed || wasWaiting != previewWaiting { preview?.syncMap(self) }
        spanning?.alignLabels(on: desktops)
        loadingMap = desktops.contains { $0.mapState == .loading }
        let missing = desktops.indices.filter { desktops[$0].mapState == .unavailable }
        canRetryImagery = !missing.isEmpty && canLoadMap
        if !missing.isEmpty {
            guard !sleeping else {
                mapError = "The map will load when your Mac is active."
                return
            }
            guard online != false else {
                mapError = "The map will load when you’re back online."
                return
            }
            // Give a transient wake or connection delay one silent retry.
            guard let index = missing.first(where: { (mapRetries[desktops[$0]]?.failures ?? 0) >= 2 }) else {
                mapError = nil
                return
            }
            mapError = desktops.count > 1
                ? "Couldn’t load the map on display \(index + 1). Retrying automatically."
                : "Couldn’t load the map. Retrying automatically."
        } else if let index = desktops.firstIndex(where: { $0.mapState == .unsupported }) {
            mapError = desktops.count > 1
                ? "Apple Maps can’t show the region on display \(index + 1). Choose a smaller range or another location."
                : "Apple Maps can’t show this region. Choose a smaller range or another location."
        } else {
            mapError = nil
        }
    }

    private var trackingEnabled: Bool { settings.wallpaperEnabled && !sleeping && online == true }

    // Permit the initial map request while waiting for the first path update.
    // Live overlays always wait for a confirmed network path.
    private var canLoadMap: Bool { settings.wallpaperEnabled && !sleeping && online != false }

    var locationHalo: MapLayers.Halo {
        guard trackingEnabled else { return .hidden }
        return motionEnabled ? .pulsing : .steady
    }

    // The local Christmas lights can animate without a network connection.
    private var wallpaperMotionEnabled: Bool {
        settings.wallpaperEnabled && !sleeping && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var motionEnabled: Bool { online == true && wallpaperMotionEnabled }

    private func stopFlights() {
        flightTask?.cancel()
        flightTask = nil
    }

    private func stopSatellites() {
        satelliteTask?.cancel()
        satelliteTask = nil
    }

    private func cancelTracking() {
        stopTransitionMonitoring()
        stopFlights()
        flightReports.discardNeighbors()
        stopSatellites()
        animationTask?.cancel()
        animationTask = nil
        stopHover()
    }

    private func stopHover() {
        guard hoverSampler.isRunning else { return }
        hoverSampler.stop()
        desktops.forEach { $0.updateHover(at: nil) }
    }

    private func updateHoverTracking() {
        guard trackingEnabled, settings.labels, desktops.contains(where: \.hasHoverTargets) else {
            stopHover()
            return
        }
        hoverSampler.start { [weak self] point in
            guard let self else { return nil }
            var deadline: TimeInterval?
            for desktop in desktops where desktop.hasHoverTargets {
                if let remaining = desktop.updateHover(at: point) {
                    deadline = min(deadline ?? .infinity, remaining)
                }
            }
            return deadline
        }
    }

    private func restartTracking() {
        cancelTracking()
        draw(animated: motionEnabled)
        updateTracking()
    }

    // The identity of a moving area stays fixed for the life of a follow.
    // Resolve its actual center only when a poll or catalog scan is due.
    private enum TrackingArea: Equatable {
        case fixed(TrackingRegion)
        case moving(display: String, target: FollowTarget, span: Int)

        var isMoving: Bool {
            if case .moving = self { return true }
            return false
        }

        static func coalesced(_ areas: [Self], roundingCenters: Bool) -> [Self] {
            var fixed = [TrackingRegion]()
            var moving = [Self]()
            for area in areas {
                switch area {
                case .fixed(let region): fixed.append(region)
                case .moving: moving.append(area)
                }
            }
            return TrackingRegion.coalesced(fixed, roundingCenters: roundingCenters).map(Self.fixed) + moving
        }

        var satelliteID: String? {
            guard case let .moving(_, target, _) = self, target.kind == .satellite else { return nil }
            return target.rawID
        }

        var flightID: String? {
            guard case let .moving(_, target, _) = self, target.kind == .aircraft else { return nil }
            return target.rawID
        }
    }

    private func regions(for areas: [TrackingArea]) -> [TrackingRegion] {
        areas.compactMap { area in
            switch area {
            case .fixed(let region):
                return region
            case .moving(let id, _, _):
                guard let desktop = desktops.first(where: { $0.display.id == id }), let map = desktop.map else { return nil }
                // The first request should already include the arriving view.
                if sessions[maps.key(for: id)]?.centering == true, let next = desktop.nextMap {
                    return TrackingRegion(center: next.center, radius: next.radius)
                }
                return TrackingRegion(center: map.center, radius: map.radius)
            }
        }
    }

    private func updateTracking() {
        // A failed map request can leave every screen on its system wallpaper.
        // Wait for the first successful map before polling or animating.
        guard trackingEnabled, hasLiveSurface else {
            cancelTracking()
            return
        }
        let selected = selectedIndex
        var areas = [TrackingArea]()
        var passes = [TrackingArea]()
        for (index, desktop) in desktops.enumerated() {
            let id = desktop.display.id
            let target = sessions[maps.key(for: id)]?.target
            let needsAnchor = index == selected && spanning != nil && target != nil
            guard !desktop.isCovered || (index == selected && panelVisible) || needsAnchor,
                  desktop.artwork != nil, let map = desktop.map else { continue }
            let preferences = maps.settings(for: id, base: base)
            let area = target.map { TrackingArea.moving(display: id, target: $0, span: preferences.span) }
                ?? .fixed(TrackingRegion(center: map.center, radius: map.radius))
            if preferences.flights { areas.append(area) }
            if preferences.satellites { passes.append(area) }
        }
        areas = TrackingArea.coalesced(areas, roundingCenters: true)
        passes = TrackingArea.coalesced(passes, roundingCenters: false)
        // Changes in one layer must not cancel a download for the other.
        if flightRegions != areas {
            stopFlights()
            // An adjacent display changing visibility must not drop aircraft
            // still flying across an active Follow viewport.
            if !areas.contains(where: \.isMoving) { flightReports.discardNeighbors() }
            flightRegions = areas
            flightNote = nil
        }
        if satelliteRegions != passes {
            stopSatellites()
            satelliteRegions = passes
            satelliteNote = nil
        }
        if areas.isEmpty {
            flightReports = .init()
        } else if flightTask == nil {
            flightTask = Task { [weak self, aircraft] in
                var resuming = true
                let tracked = Set(areas.compactMap(\.flightID))
                while !Task.isCancelled {
                    do {
                        guard let regions = self?.regions(for: areas), !regions.isEmpty else { return }
                        let poll = try await aircraft.poll(regions: regions)
                        guard !Task.isCancelled, self != nil else { return }
                        let first = (self?.flights.isEmpty == true && !poll.flights.isEmpty)
                            || (resuming && self?.flights != poll.flights)
                        resuming = false
                        self?.acceptFlightReports(poll.flights, tracking: tracked)
                        self?.flightNote = poll.partialFailure ? "Some flight regions are unavailable. Retrying automatically." : nil
                        self?.updateAnimation(refreshNow: first || self?.sessions.isEmpty == false)
                        // Reacquire by airframe after a gap or a long sleep.
                        // Publish the region first so other aircraft needn't wait.
                        for id in tracked where !poll.flights.contains(where: { $0.id == id }) {
                            try Task.checkCancellation()
                            guard let lookup = FlightLookup(id, kind: .hex),
                                  let found = try? await aircraft.lookup(lookup),
                                  let report = found.first(where: { $0.id == id }) else { continue }
                            try Task.checkCancellation()
                            self?.acceptRecoveredFlight(report)
                        }
                        try await Task.sleep(until: poll.nextRefresh, tolerance: .milliseconds(50), clock: .continuous)
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.flightNote = "Flight feed unavailable. Retrying automatically."
                        await Tracking.delay(FlightService.interval)
                    }
                }
            }
        }
        if passes.isEmpty {
            satellites = []
        } else if satelliteTask == nil {
            satelliteTask = Task { [weak self, orbits] in
                var catalog = [Satellite]()
                var resuming = true
                var nextDownload = Date.distantPast
                while !Task.isCancelled {
                    if Date.now >= nextDownload {
                        do {
                            catalog = try await orbits.fetch()
                            try Task.checkCancellation()
                            let refresh = await orbits.refreshDate
                            let warning = await orbits.warning
                            guard !Task.isCancelled else { return }
                            if self?.base.pendingSatelliteIDs.isEmpty == false {
                                self?.settings.resolveSatelliteNames(in: catalog)
                            }
                            self?.satelliteNote = warning
                            nextDownload = refresh ?? Date.now.addingTimeInterval(1_800)
                        } catch {
                            guard !Task.isCancelled else { return }
                            self?.satelliteNote = error.localizedDescription
                            nextDownload = Date.now.addingTimeInterval(1_800)
                        }
                    }
                    guard !Task.isCancelled else { return }
                    if catalog.isEmpty {
                        self?.satellites = []
                        self?.updateAnimation(refreshNow: true)
                        await Tracking.delay(max(0, nextDownload.timeIntervalSinceNow))
                        continue
                    }
                    guard let regions = self?.regions(for: passes), !regions.isEmpty else { return }
                    let now = CACurrentMediaTime()
                    let delays = self?.desktops.compactMap { desktop -> TimeInterval? in
                        guard !desktop.isCovered else { return nil }
                        let delay = desktop.motion.displayDelay(at: now)
                        return delay > 0 ? delay : nil
                    } ?? []
                    let nearby = await Tracking.nearby(catalog, regions: regions,
                                                       including: Set(passes.compactMap(\.satelliteID)),
                                                       displayDelays: Set(delays))
                    guard !Task.isCancelled else { return }
                    let first = resuming || (self?.satellites.isEmpty == true && !nearby.isEmpty)
                    resuming = false
                    self?.satellites = nearby
                    self?.updateAnimation(refreshNow: first || self?.sessions.isEmpty == false)
                    await Tracking.delay(10)
                }
            }
        }
        updateAnimation()
    }

    private func acceptFlightReports(_ reports: [Flight], tracking ids: Set<String>) {
        let views = flightRegions.compactMap { area -> Projection? in
            guard case .moving(let id, _, _) = area else { return nil }
            return desktops.first(where: { $0.display.id == id })?.map
        }
        flightReports.update(reports, tracking: ids, views: views, at: sampleDate())
    }

    private func acceptRecoveredFlight(_ report: Flight) {
        flightReports.acceptTarget(report)
        updateAnimation(refreshNow: true)
    }

    private func updateAnimation(refreshNow: Bool = false) {
        guard trackingEnabled, hasLiveSurface else { return }
        if flights.isEmpty && satellites.isEmpty {
            if animationTask != nil {
                animationTask?.cancel()
                animationTask = nil
                draw()
            }
            return
        }
        // Paint a newly available feed immediately, including with Reduce Motion.
        if refreshNow { draw(animated: motionEnabled) }
        guard animationTask == nil else { return }
        animationTask = Task { [weak self] in
            var lastSample = ContinuousClock.now
            while !Task.isCancelled {
                let interval = self?.motionEnabled == true ? Tracking.animationInterval : 3
                if self?.sessions.isEmpty == false {
                    // Include draw time in the interval. A fast satellite can
                    // travel several screen points in the normal timer tolerance.
                    do {
                        try await Task.sleep(until: lastSample + .seconds(interval),
                                             tolerance: .milliseconds(2), clock: .continuous)
                    } catch { return }
                } else {
                    await Tracking.delay(interval)
                }
                guard !Task.isCancelled, let self else { return }
                lastSample = .now
                draw(animated: motionEnabled)
            }
        }
    }

    private func stopTransitionMonitoring() {
        guard let transitionTask else { return }
        transitionTask.cancel()
        self.transitionTask = nil
        let now = CACurrentMediaTime()
        for desktop in desktops { desktop.updateMotion(nil, at: now, reset: true) }
    }

    private func updateTransitionMonitoring(active: Bool) {
        guard active else {
            stopTransitionMonitoring()
            return
        }
        guard transitionTask == nil else { return }
        transitionTask = Task { [weak self] in
            let probe = DesktopTransitionProbe()
            while !Task.isCancelled, self != nil {
                let windows = await DesktopTransitionProbe.windows()
                guard !Task.isCancelled else { return }
                let changes = probe.poll(windows)
                self?.handleTransitions(changes, from: probe, at: CACurrentMediaTime())
                do { try await Task.sleep(for: .milliseconds(90), tolerance: .milliseconds(10)) }
                catch { return }
            }
        }
    }

    private func handleTransitions(_ changes: [DesktopTransitionProbe.Change], from probe: DesktopTransitionProbe,
                                   at now: CFTimeInterval) {
        guard !changes.isEmpty || desktops.contains(where: { $0.motion.isHeld }) else { return }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        var resumed = Set<String>()
        for desktop in desktops {
            // All slices of a spanning map share one camera and sample.
            let display = desktop.display.frame
            let frame = CGRect(x: display.minX, y: top - display.maxY, width: display.width, height: display.height)
            let event = probe.event(for: spanning == nil ? frame : nil,
                                    continuingSwipe: desktop.motion.isSwitchingSpaces, changes: changes)
            if let elapsed = desktop.updateMotion(event, at: now) {
                let key = maps.key(for: desktop.display.id)
                if resumed.insert(key).inserted { sessions[key]?.resume(after: elapsed) }
            }
        }
        if !resumed.isEmpty { draw(animated: motionEnabled) }
    }

    private func updateCameras(at date: Date, animated: Bool, mediaTime: CFTimeInterval) -> Projection? {
        guard !sessions.isEmpty, hasLiveSurface else { return nil }
        var updated = Set<String>()
        var nextShared: Projection?
        for (index, desktop) in desktops.enumerated() {
            let id = desktop.display.id
            let key = maps.key(for: id)
            guard !desktop.motion.isHeld, let session = sessions[key],
                  spanning != nil || !desktop.isCovered || (index == selectedIndex && panelVisible) else { continue }
            let preferences = maps.settings(for: id, base: base)
            let span = Double(preferences.span)
            if animated { desktop.sampleFollow(session, at: date, mediaTime: mediaTime) }
            if updated.insert(key).inserted {
                let recovery = desktop.motion.recoveryDates(at: date, mediaTime: mediaTime)
                let sample = session.target.sample(at: date, animated: animated,
                                                   flights: preferences.flights ? flights : [],
                                                   satellites: preferences.satellites ? satellites : [],
                                                   recoveryDates: recovery)
                // Hold the last supported center while crossing MapKit's polar limit.
                let layout = spanning?.layout
                let anchor = layout?.anchor ?? desktop.display.frame
                let view = sample.flatMap { camera in
                    Projection(spanning: camera.center, anchor: anchor, viewport: anchor, span: span)
                }
                session.update(view == nil ? nil : sample, at: date, continuingIn: animated ? view : nil,
                               recovering: recovery != nil)
                if let layout {
                    let camera = session.camera
                    spanning = SpanningTraffic(layout: layout, center: camera.center, span: span)
                    if let frame = spanning?.frame {
                        nextShared = Projection(spanning: camera.next, anchor: layout.anchor, viewport: frame, span: span)
                            ?? spanning?.map
                    }
                }
            }
            let waiting = desktop.waitingForMap
            if desktop.pan(to: session.camera, span: span, at: mediaTime, offline: online == false), canLoadMap {
                loadMap(on: desktop)
                updateMapStatus()
            } else if waiting != desktop.waitingForMap {
                updateMapStatus()
            }
        }
        if nextShared != nil { spanning?.alignLabels(on: desktops) }
        return nextShared
    }

    private func draw(animated: Bool = false) {
        if !animated { stopTransitionMonitoring() }
        let date = sampleDate()
        // Stop the animation clock during an extended provider cooldown.
        if !flights.isEmpty && flights.allSatisfy({ date.timeIntervalSince($0.observedAt) > Flight.lifetime }) {
            flightReports = .init()
            if satellites.isEmpty {
                animationTask?.cancel()
                animationTask = nil
            }
        }
        // Offline transitions must clear even icons already fading out.
        let halo = locationHalo
        let animateWallpaper = wallpaperMotionEnabled
        let fadeChanges = online == true && animateWallpaper
        let activePreview = preview?.suspended == true ? nil : preview
        activePreview?.setHalo(followTarget == nil && !previewIsPlaceholder ? halo : .hidden)
        let selected = selectedIndex
        let mediaTime = CACurrentMediaTime()
        let nextShared = updateCameras(at: date, animated: animated, mediaTime: mediaTime)
        // Sample once in the shared map. All windows interpolate the same
        // positions and keep their layers alive across internal boundaries.
        let activeSpan = desktops.first?.motion.isHeld == true ? nil : spanning
        let shared = activeSpan?.sample(at: date, mediaTime: mediaTime, desktops: desktops,
                                      previewIDs: activePreview?.trackedIDs ?? [], settings: settings,
                                      animated: animated, flights: flightReports.visible(following: followTarget),
                                      satellites: satellites, nextMap: nextShared,
                                      focusedID: followLost ? nil : followTarget?.id,
                                      centering: sessions[profileKey]?.centering == true)
        var choices = [FollowTarget]()
        for (index, desktop) in desktops.enumerated() {
            guard !desktop.motion.isHeld else { continue }
            guard !desktop.isCovered || (index == selected && panelVisible) else { continue }
            desktop.setHalo(halo)
            let preferences = maps.settings(for: desktop.display.id, base: base)
            let session = sessions[maps.key(for: desktop.display.id)]
            let markers = desktop.refresh(at: date, animated: animated, fadeChanges: fadeChanges,
                                          flights: preferences.flights ? flightReports.visible(following: session?.target) : [],
                                          satellites: preferences.satellites ? satellites : [],
                                          settings: preferences, preview: index == selected ? activePreview : nil,
                                          mediaTime: mediaTime, shared: shared,
                                          focusedID: session?.lost == false ? session?.target.id : nil,
                                          centering: session?.centering == true,
                                          animateBokeh: animateWallpaper)
            if panelVisible && (index == selected || spanning != nil) {
                choices.append(contentsOf: markers.map(FollowTarget.init))
            }
            if index == selected {
                let count = markers.count { $0.kind == .aircraft }
                if flightCount != count { flightCount = count }
                if satelliteCount != markers.count - count { satelliteCount = markers.count - count }
            }
        }
        if panelVisible, desktops.indices.contains(selected), !desktops[selected].motion.isHeld {
            if spanning != nil {
                var seen = Set<String>()
                choices.removeAll { !seen.insert($0.id).inserted }
            }
            choices.sort { $0.label == $1.label ? $0.id < $1.id : $0.label < $1.label }
            if followChoices != choices { followChoices = choices }
        }
        updateHoverTracking()
        let moving = animated && (!flights.isEmpty || !satellites.isEmpty)
        updateTransitionMonitoring(active: moving && desktops.contains { !$0.isCovered && $0.hasTraffic })
    }

    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        atLogin = status == .enabled || status == .requiresApproval
        loginNote = status == .requiresApproval ? "Enable SkyAbove under Login Items in System Settings." : nil
    }

    func loginChanged(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLoginStatus()
        } catch {
            refreshLoginStatus()
            loginNote = error.localizedDescription
        }
    }
}
