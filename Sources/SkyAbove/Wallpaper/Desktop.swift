import AppKit

/// This borderless, click-through window is above the system wallpaper
/// but below Finder. Closing it exposes the existing wallpaper immediately.
@MainActor
final class Desktop: NSObject, NSWindowDelegate {
    let window: NSWindow
    let display: DisplayInfo
    private(set) var isCovered = false
    private var hasBeenVisible = false
    private var pendingCover: Task<Void, Never>?
    private var restoringTraffic = false
    var visibilityChanged: (() -> Void)?
    private let surface = CALayer()
    private(set) var motion = DesktopMotion()

    func sampleFollow(_ session: FollowSession, at date: Date, mediaTime: CFTimeInterval) {
        motion.sampleFollow(ObjectIdentifier(session), at: date, mediaTime: mediaTime)
    }
    private let transition = MapTransition()
    private var mapLayers: MapLayers { transition.map }
    private let imagery: AppleImagery
    private let scale: Double
    private var renderTask: Task<Void, Never>?
    private var traffic: TrafficLayer?
    private(set) var map: Projection?
    private(set) var nextMap: Projection?
    private var returnSnapshot: Snapshot?
    private(set) var mapMotion: MapMotion?
    var visibleCityLabels: [CGRect] {
        guard let artwork else { return [] }
        return mapMotion?.labels(artwork.cityLabels, sourceSize: artwork.size) ?? artwork.cityLabels
    }
    private var layout: SpanLayout?
    private var mapFrame: CGRect { layout?.frame(for: display) ?? display.frame }
    private var canvas: CGRect?
    private struct RenderKey: Equatable {
        let viewport: AppleImagery.Viewport
        let palette: Palette
        let placeNames: Bool
        let showsCenter: Bool
        let canvas: CGRect?
        let following: Bool
    }
    private var lastRender: RenderKey?
    var requestedAppearance: MapAppearance? { lastRender?.viewport.style }
    var trackedIDs: Set<String> { traffic?.trackedIDs ?? [] }
    var hasTraffic: Bool { traffic?.hasTraffic == true }
    private var renderAllowsNetwork = false

    /// Keep local layer time continuous across the hold. Traffic, map pans,
    /// labels and hover hit-testing all convert from the same media clock.
    @discardableResult
    func updateMotion(_ event: DesktopTransitionProbe.Event?, at now: CFTimeInterval,
                      reset: Bool = false) -> TimeInterval? {
        let held = motion.isHeld
        let switching = motion.isSwitchingSpaces
        let adjustment: TimeInterval?
        if reset {
            motion = DesktopMotion()
            adjustment = nil
        } else {
            adjustment = motion.advance(event, at: now)
        }
        if !switching && motion.isSwitchingSpaces { cancelPendingCover() }
        guard held != motion.isHeld else { return nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if held {
            surface.beginTime += adjustment ?? 0
            surface.timeOffset = 0
            surface.speed = 1
            // A cancelled swipe may never send another occlusion notification.
            if switching && !isCovered { checkOcclusion() }
        } else {
            let time = surface.convertTime(now, from: nil)
            surface.speed = 0
            surface.timeOffset = time
        }
        return adjustment
    }

    func useSharedObstacles(_ labels: [CGRect], screens: [CGRect]) {
        traffic?.cityLabels = labels
        traffic?.displayBounds = screens
    }

    func collectPositions(at time: CFTimeInterval, into starts: inout [String: CGPoint],
                          focusedID: String?, cameraScale: Double?) {
        guard let traffic, traffic.canContinue(focusedID: focusedID, cameraScale: cameraScale) else { return }
        traffic.collectPositions(at: time, into: &starts)
    }

    // The panel can keep this value without retaining the window or any live layers.
    struct Snapshot {
        let artwork: MapArtwork
        let viewport: AppleImagery.Viewport
        let span: Double
        let palette: Palette
        let placeNames: Bool
        let showsCenter: Bool
    }
    private(set) var snapshot: Snapshot?
    // A placeholder can be displayed and handed to a replacement window. It
    // never supplies geography, label obstacles, hover targets or live feeds.
    private var placeholder: Snapshot?
    var displayedSnapshot: Snapshot? { snapshot ?? placeholder }
    var waitingForMap: Bool { transition.waiting }
    var artwork: MapArtwork? { snapshot?.artwork }
    private(set) var mapState: MapState = .unavailable

    func continueTransition(from previous: Desktop) {
        transition.continueTransition(from: previous.transition)
    }

    enum MapState { case loading, ready, unavailable, unsupported }

    convenience init(screen: NSScreen) {
        self.init(display: DisplayInfo.current.first { $0.frame == screen.frame } ??
            DisplayInfo(id: screen.localizedName, name: screen.localizedName, frame: screen.frame,
                        scale: screen.backingScaleFactor))
        window.delegate = self
    }

    convenience init(frame: CGRect, scale: Double, imagery: AppleImagery = AppleImagery()) {
        self.init(display: DisplayInfo(id: "desktop-\(frame.minX)-\(frame.minY)", name: "Display",
                                      frame: frame, scale: scale), imagery: imagery)
    }

    init(display: DisplayInfo, imagery: AppleImagery = AppleImagery()) {
        self.display = display
        let frame = display.frame
        let scale = display.scale
        self.scale = scale
        self.imagery = imagery
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.setFrame(frame, display: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.backgroundColor = .black
        window.isOpaque = true
        window.ignoresMouseEvents = true
        window.isExcludedFromWindowsMenu = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.canHide = false
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        surface.frame = view.bounds
        surface.contentsScale = scale
        surface.addSublayer(mapLayers.layer)
        view.layer = surface
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        window.contentView = view
    }

    var radius: Double? { map?.radius }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        checkOcclusion()
    }

    func recheckVisibility() {
        if displayedSnapshot != nil, !window.isVisible { window.orderFrontRegardless() }
        checkOcclusion()
    }

    // A Space transition can briefly obscure even a stationary, all-Spaces window.
    // Keep its layers and feed deadlines intact until coverage is continuous.
    func checkOcclusion(grace: Duration = .seconds(5),
                        visible: @escaping (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }) {
        // Only visible windows participate in occlusion tracking.
        guard window.isVisible else { return }
        if visible(window) {
            // AppKit can report a new window as occluded until its first frame.
            let wasObscured = hasBeenVisible && pendingCover != nil
            hasBeenVisible = true
            cancelPendingCover()
            if isCovered {
                setCovered(false)
            } else if wasObscured, mapState == .unavailable {
                // A short cover keeps animations alive, but a failed map still needs a retry.
                visibilityChanged?()
            }
            return
        }
        guard !isCovered, !motion.isSwitchingSpaces, pendingCover == nil else { return }
        let deadline = ContinuousClock.now + grace
        pendingCover = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            pendingCover = nil
            guard window.isVisible, !visible(window) else { return }
            setCovered(true)
        }
    }

    private func cancelPendingCover() {
        pendingCover?.cancel()
        pendingCover = nil
    }

    func setCovered(_ covered: Bool) {
        guard covered != isCovered else { return }
        isCovered = covered
        if covered {
            // Retire infinite animations (rotors and beacons) as well as moves.
            traffic?.update([], labels: false, fadeChanges: false)
            mapLayers.setHalo(.hidden)
            mapLayers.panEvergreen(nil)
            mapLayers.removeBokeh()
            restoringTraffic = true
        }
        visibilityChanged?()
    }

    func reload(atlas: MapData, center: GeoPoint, settings: Preferences, appearance: MapAppearance,
                allowNetwork: Bool, restoring saved: Snapshot? = nil, layout: SpanLayout? = nil,
                canvas: CGRect? = nil, following kind: Marker.Kind? = nil, completion: @escaping () -> Void) {
        let previousFrame = trafficFrame
        self.layout = layout
        self.canvas = canvas
        let frame = mapFrame
        let previousZoom = map?.pointsPerKM
        let following = kind != nil
        let wasFollowing = lastRender?.following == true
        let home = wasFollowing && !following ? returnSnapshot : nil
        if !following {
            returnSnapshot = nil
            nextMap = nil
            mapMotion = nil
        } else if !wasFollowing {
            returnSnapshot = snapshot
        }
        let span = Double(settings.span)
        let visible = projection(center: center, span: span, frame: frame)
        map = visible
        let abstract = appearance.base.isAbstract
        let buffer = abstract ? nil : kind.flatMap { bufferedProjection(center: center, span: span, kind: $0) }
        let requested = buffer ?? visible
        let showsCenter = !abstract && !following && (layout == nil || layout?.anchor == frame)
        let key = requested.map {
            let pixels = following && !abstract ? $0.size.applying(mapToWindow) : display.frame.size
            let viewport = AppleImagery.Viewport($0, scale: scale, style: appearance, displaySize: pixels)
            return RenderKey(viewport: viewport, palette: settings.palette, placeNames: settings.placeNames,
                             showsCenter: showsCenter, canvas: canvas, following: following)
        }
        // A background location fix, wake or connectivity change must not
        // discard a perfectly usable buffer or start a request on every tick.
        if following, wasFollowing || abstract, let snapshot, let visible, previousFrame == trafficFrame,
           previousZoom == visible.pointsPerKM, snapshot.viewport.size == requested?.size,
           snapshot.viewport.style == appearance, snapshot.palette == settings.palette,
           snapshot.placeNames == settings.placeNames, !snapshot.showsCenter,
           abstract || !MapMotion(source: snapshot.viewport, map: visible, next: nextMap ?? visible, time: 0).needsRefresh,
           mapState == .ready {
            // Starting a pan on the same texture must keep the existing
            // traffic and trails alive, including the selected icon.
            if !wasFollowing {
                lastRender = key
                surface.masksToBounds = true
            }
            return
        }
        if following, !abstract, !allowNetwork, let snapshot {
            renderTask?.cancel()
            if snapshot.artwork.style.isAbstract && transition.waiting { transition.display(snapshot.artwork) }
            mapState = .ready
            return
        }
        if let key, lastRender == key, previousFrame == trafficFrame,
           (mapState == .ready && snapshot?.viewport == key.viewport && snapshot?.palette == settings.palette &&
            snapshot?.placeNames == settings.placeNames && snapshot?.showsCenter == showsCenter) ||
            (mapState == .loading && (abstract || renderAllowsNetwork == allowNetwork)) { return }
        renderAllowsNetwork = allowNetwork
        renderTask?.cancel()
        lastRender = key
        // Detach the old coordinates immediately, but leave their pixels on
        // screen. A series of replacements shares one uninterrupted transition.
        // Hiding the dot is a style change, not a new viewport. Keep the
        // matching overlay live if switching back to Apple Maps fails.
        if !following, let existing = snapshot, key?.viewport.coversSameArea(as: existing.viewport) != true ||
            (existing.showsCenter != showsCenter && existing.artwork.style.isAbstract == abstract) {
            traffic?.remove()
            traffic = nil
            mapLayers.setHalo(.hidden)
            if !abstract { imagery.clear() }
            placeholder = existing
            snapshot = nil
        }
        if displayedSnapshot == nil, let saved,
           key?.viewport.coversSameArea(as: saved.viewport) != true || saved.showsCenter != showsCenter {
            showPlaceholder(saved)
        }
        guard let requested, let key else {
            if let displayedSnapshot { transition.wait(over: displayedSnapshot.artwork) }
            else { window.orderOut(nil) }
            mapState = .unsupported
            return
        }
        let viewport = key.viewport
        if let saved = saved ?? home ?? displayedSnapshot, saved.viewport.coversSameArea(as: viewport), saved.showsCenter == showsCenter {
            // Keep the last image visible even if a new style is still loading.
            imagery.restore(saved.artwork.background, for: saved.viewport)
            if snapshot?.artwork.id != saved.artwork.id || previousFrame != trafficFrame || wasFollowing != following {
                install(saved)
            }
            if saved.viewport.style == appearance, saved.palette == settings.palette,
               saved.placeNames == settings.placeNames {
                if transition.waiting { transition.display(saved.artwork) }
                mapState = .ready
                return
            }
        }
        if let existing = displayedSnapshot, !following || existing.viewport.style != appearance {
            transition.wait(over: existing.artwork)
        }
        mapState = .loading
        let detailScale = artworkScale
        let reuseTraffic = following && wasFollowing && previousFrame == trafficFrame &&
            snapshot?.palette == settings.palette && snapshot?.viewport.style == appearance &&
            (!abstract || snapshot?.span == span)
        renderTask = Task { [weak self, imagery] in
            do {
                guard let image = try await imagery.image(for: requested, viewport: viewport, allowNetwork: allowNetwork) else {
                    throw URLError(.resourceUnavailable)
                }
                let painter = MapPainter(map: requested, palette: settings.palette, placeNames: settings.placeNames,
                                         showsCenter: showsCenter)
                let rendered = try await painter.render(atlas: atlas, scale: detailScale, imagery: image, appearance: appearance)
                guard !Task.isCancelled, let self else { return }
                install(Snapshot(artwork: rendered, viewport: viewport, span: span, palette: settings.palette,
                                 placeNames: settings.placeNames, showsCenter: showsCenter), reuseTraffic: reuseTraffic)
                mapState = .ready
            } catch {
                guard !Task.isCancelled, let self else { return }
                if let artwork, !following || artwork.style.isAbstract {
                    // A failed style change still has a geographically correct map.
                    transition.display(artwork)
                }
                if displayedSnapshot == nil, allowNetwork, !window.isVisible {
                    // Keep receiving reveal events even if the very first map
                    // failed. The click-through window shows the system wallpaper.
                    window.isOpaque = false
                    window.backgroundColor = .clear
                    hasBeenVisible = false
                    window.orderFrontRegardless()
                    if window.delegate === self { checkOcclusion() }
                }
                mapState = .unavailable
            }
            completion()
        }
    }

    private func projection(center: GeoPoint, span: Double, frame: CGRect) -> Projection? {
        Projection(spanning: center, anchor: layout?.anchor ?? mapFrame, viewport: frame, span: span,
                   snapshotScale: layout?.requestScale(for: display) ?? 1)
    }

    private func bufferedProjection(center: GeoPoint, span: Double, kind: Marker.Kind) -> Projection? {
        let frame = mapFrame
        let length = max(frame.width, frame.height)
        // Leave more room at close range, where a satellite can traverse
        // an entire screen in under half a minute. Taper at the polar limit.
        let fraction = kind == .satellite ? max(0.14, 64 / span) : max(0.05, 20 / span)
        let margin = length * min(0.35, fraction)
        for factor in [1.0, 0.5, 0.25] {
            let padding = (factor * margin).rounded(.up)
            let area = frame.insetBy(dx: -padding, dy: -padding)
            // Bound the total pixel count even on a narrow portrait display.
            let pixelBudget = 2 * display.frame.width * display.frame.height
            let limit = sqrt(pixelBudget / (area.width * area.height))
            // In Span the common MapKit zoom takes priority at the seams.
            let cap = min(8192 / (max(area.width, area.height) * scale),
                          layout?.requestScale(for: display) ?? min(1, limit))
            if let buffered = Projection(spanning: center, anchor: layout?.anchor ?? frame,
                                         viewport: area, span: span,
                                         snapshotScale: cap) {
                return buffered
            }
        }
        return nil
    }

    // Returns true when there is space to start the next map request. A
    // pending request is allowed to finish even as the live center moves.
    func pan(to camera: FollowCamera, span: Double, at time: CFTimeInterval, offline: Bool) -> Bool {
        guard let visible = projection(center: camera.center, span: span, frame: mapFrame) else {
            return mapState == .ready
        }
        let next = projection(center: camera.next, span: span, frame: mapFrame) ?? visible
        map = visible
        nextMap = next
        guard let snapshot else { return mapState == .unsupported }
        // Local styles don't need new images as the camera moves. Christmas
        // wraps the existing texture when sampling traffic below.
        if snapshot.artwork.style.isAbstract {
            if transition.waiting && mapState != .loading { transition.display(snapshot.artwork) }
            return mapState == .unsupported
        }
        let motion = MapMotion(source: snapshot.viewport, map: visible, next: next, time: time,
                               offline: offline && (layout == nil || layout?.anchor == mapFrame))
        mapMotion = motion
        if motion.coversView {
            if transition.waiting && mapState != .loading { transition.display(snapshot.artwork) }
            mapLayers.pan(motion, toDisplay: mapToWindow)
            if canvas == nil { traffic?.cityLabels = visibleCityLabels }
        } else {
            transition.wait(over: snapshot.artwork)
        }
        return mapState == .unsupported || (mapState == .ready && motion.needsRefresh)
    }

    // Only transparent traffic layers use the entire shared coordinate space.
    private var trafficFrame: CGRect {
        (canvas ?? mapFrame).offsetBy(dx: -mapFrame.minX, dy: -mapFrame.minY)
    }

    private var mapToWindow: CGAffineTransform {
        CGAffineTransform(scaleX: display.frame.width / mapFrame.width, y: display.frame.height / mapFrame.height)
    }

    // Keep symbols sharp on dense panels without making extreme calibration
    // values allocate arbitrarily large glyphs.
    private var artworkScale: Double {
        min(4, max(1, scale * max(mapToWindow.a, mapToWindow.d)))
    }

    // The display may have been rotated or resized. Fill it with a centered
    // crop until a correctly projected map is available at its new resolution.
    private func showPlaceholder(_ saved: Snapshot) {
        placeholder = saved
        let size = saved.artwork.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.masksToBounds = true
        transition.display(saved.artwork)
        mapLayers.layer.position = CGPoint(x: surface.bounds.midX, y: surface.bounds.midY)
        mapLayers.setMapScale(max(surface.bounds.width / size.width, surface.bounds.height / size.height))
        CATransaction.commit()
        showWindow()
    }

    private func install(_ snapshot: Snapshot, reuseTraffic: Bool = false) {
        placeholder = nil
        self.snapshot = snapshot
        let artwork = snapshot.artwork
        if artwork.style.isAbstract { mapMotion = nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        transition.display(artwork, seamless: reuseTraffic)
        mapLayers.endPan()
        mapLayers.layer.position = CGPoint(x: surface.bounds.midX, y: surface.bounds.midY)
        mapLayers.layer.setAffineTransform(mapToWindow)
        surface.masksToBounds = canvas != nil || lastRender?.following == true
        if !reuseTraffic || traffic == nil {
            traffic?.remove()
            traffic = TrafficLayer(parent: surface, scale: artworkScale, palette: snapshot.palette,
                                   cityLabels: artwork.cityLabels, lightExplore: artwork.lightExplore,
                                   frame: trafficFrame, mapToWindow: mapToWindow, style: artwork.style, span: snapshot.span)
        }
        CATransaction.commit()
        showWindow()
    }

    private func showWindow() {
        if !window.isOpaque {
            window.backgroundColor = .black
            window.isOpaque = true
        }
        if !window.isVisible { window.orderFrontRegardless() }
        if window.delegate === self { checkOcclusion() }
    }

    func setDarkMode(_ dark: Bool) {
        transition.setDarkMode(dark)
    }

    func setHalo(_ state: MapLayers.Halo) {
        mapLayers.setHalo(isCovered || nextMap != nil || snapshot?.showsCenter != true ? .hidden : state)
    }

    func refresh(at date: Date, animated: Bool, fadeChanges: Bool, flights: [Flight], satellites: [Satellite],
                 settings: Preferences, preview: PreviewOverlay.Viewport? = nil,
                 mediaTime: CFTimeInterval = CACurrentMediaTime(), shared: SpanningTraffic.Sample? = nil,
                 focusedID: String? = nil, centering: Bool = false, animateBokeh: Bool? = nil) -> [Marker] {
        if let motion = mapMotion, motion.coversView { preview?.pan(motion) }
        guard let map, let traffic, mapMotion?.coversView != false else {
            traffic?.update([], labels: false, fadeChanges: false)
            preview?.clearTraffic()
            return []
        }
        // Stardust needs both ends of the pass to place marks between
        // samples. The shared sampler already requests both for every style.
        let christmas = artwork?.style == .christmas
        let camera = christmas ? nextMap.map { ArtworkCamera(map: map, next: $0) } : nil
        if christmas {
            let motion = mapLayers.panEvergreen(camera: camera, at: mediaTime,
                                                animated: fadeChanges, covered: isCovered)
            let animate = animateBokeh ?? fadeChanges
            if !isCovered { mapLayers.setBokeh(animated: animate) }
            preview?.showEvergreen(motion, animateBokeh: animate, delay: surface.beginTime)
        }
        // A scaled preview can still show part of an icon after it clears the desktop.
        let markers = shared?.markers ?? Marker.samples(at: date, map: map, flights: flights, satellites: satellites,
                                     animated: animated, units: settings.units, subscriptions: settings.activeSubscriptions,
                                     continuing: traffic.trackedIDs.union(preview?.trackedIDs ?? []),
                                     restoring: christmas || (restoringTraffic && !isCovered), nextMap: nextMap, focusedID: focusedID,
                                     centering: centering,
                                     recoveryDates: animated ? motion.recoveryDates(at: date, mediaTime: mediaTime) : nil)
        // A visible settings panel can still need samples from the selected screen.
        let inView: [Marker]
        if isCovered {
            inView = markers.filter { map.bounds.contains($0.point) }
        } else {
            let hadTargets = traffic.hasHoverTargets
            // The desktop layer uses shared canvas coordinates. The preview
            // below receives markers shifted back into this screen's frame.
            var layerCamera = camera
            if canvas != nil {
                let frame = trafficFrame
                layerCamera?.transform = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
            }
            inView = traffic.update(markers, labels: settings.labels, fadeChanges: fadeChanges,
                                    restoring: restoringTraffic, at: mediaTime, sharedStarts: shared?.starts,
                                    focusedID: focusedID, artworkCamera: layerCamera)
            restoringTraffic = false
            // The shared sampler may already be waiting for a move on another display.
            if !hadTargets && traffic.hasHoverTargets { updateHover(at: NSEvent.mouseLocation) }
        }
        if canvas != nil {
            let frame = trafficFrame
            let shift = CGAffineTransform(translationX: frame.minX, y: frame.minY)
            preview?.set(markers.map { $0.transformed(by: shift) }, in: map.size, fadeChanges: fadeChanges,
                         focusedID: focusedID, artworkCamera: camera, at: mediaTime)
            let visible = map.bounds.offsetBy(dx: -frame.minX, dy: -frame.minY)
            return markers.filter { visible.contains($0.point) }
        }
        preview?.set(markers, in: map.size, fadeChanges: fadeChanges, focusedID: focusedID,
                     artworkCamera: camera, at: mediaTime)
        return inView
    }

    var hasHoverTargets: Bool { map != nil && traffic?.hasHoverTargets == true }

    @discardableResult
    func updateHover(at screenPoint: CGPoint?) -> TimeInterval? {
        guard let traffic, traffic.hasHoverTargets else { return nil }
        guard let screenPoint, map != nil else { return traffic.updateHover(nil) }
        // Keep a pointer sample even on other displays. A move across the
        // screen boundary can land directly on a target in one sample.
        let pointer: CGPoint
        if let layout, let canvas {
            guard let point = layout.mapPoint(at: screenPoint) else { return traffic.updateHover(nil) }
            pointer = CGPoint(x: point.x - canvas.minX, y: point.y - canvas.minY)
        } else {
            guard display.frame.contains(screenPoint) else { return traffic.updateHover(nil) }
            pointer = CGPoint(x: screenPoint.x - display.frame.minX, y: screenPoint.y - display.frame.minY)
        }
        let deadline = traffic.updateHover(pointer) {
            window.occlusionState.contains(.visible) && Self.desktopIsExposed(at: screenPoint)
        }
        // An open label can move away even when the pointer is stationary.
        return deadline ?? (traffic.hoverIsActive ? HoverSampler.interval : nil)
    }

    // A partially visible wallpaper can be covered at the pointer. Check only
    // the level of the window that would receive a click, never its contents.
    private static func desktopIsExposed(at point: CGPoint) -> Bool {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0 else { return true }
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]],
              let level = info.first?[kCGWindowLayer as String] as? Int else { return false }
        return level <= Int(CGWindowLevelForKey(.desktopIconWindow))
    }

    func close() {
        visibilityChanged = nil
        window.delegate = nil
        cancelPendingCover()
        renderTask?.cancel()
        renderTask = nil
        traffic?.remove()
        traffic = nil
        snapshot = nil
        placeholder = nil
        map = nil
        lastRender = nil
        mapMotion = nil
        nextMap = nil
        returnSnapshot = nil
        mapState = .unavailable
        imagery.clear()
        transition.clear()
        window.orderOut(nil)
        window.close()
    }
}
