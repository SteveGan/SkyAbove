import AppKit

/// Retain one layer tree for each visible object. Core Animation moves these
/// between low-frequency position samples without re-rasterizing the map.
@MainActor
final class TrafficLayer {
    private static let fadeDuration = 0.4
    private static let outgoingLayerName = "SkyAbove.outgoingTraffic"

    private enum Depth {
        static let followed = Marker.Kind.satellite.depth(subscribed: true) + 1
        static let fadingLabel = followed + 1
        static let activeLabel = fadingLabel + 1
    }

    /// Static exports have no pointer and retain the original sparse captions.
    enum LabelMode { case hover, preview, automatic }

    @MainActor
    private final class ObjectLayers {
        private static let linear = CAMediaTimingFunction(name: .linear)
        // CALayer.add copies the animation. This main-actor template avoids
        // creating another source animation per icon at every sample.
        private static let movement: CABasicAnimation = {
            let animation = CABasicAnimation(keyPath: "position")
            animation.fillMode = .backwards
            animation.timingFunction = linear
            return animation
        }()

        let container = CALayer()
        let heading = CALayer()
        let icon = CALayer()
        let christmasEffect: CALayer?
        private var rotor: CALayer?
        private var focused = false
        private var halo: CALayer?
        var outerRadius: CGFloat { halo.map { $0.bounds.width / 2 } ?? Sprite.width / 2 }
        var track: SatelliteTrackLayer?
        var subscriptionTitle: String?
        var subscriptionCaption: CALayer?
        var beacon: SubscriptionBeacon?
        let label = CALayer()
        private var hoverAnchor: CALayer?
        var symbol: Marker.Icon?
        var labelContent: Flight.HoverLabel?
        var leavingAt: CFTimeInterval?
        private var motion = TrafficLabels.Motion(start: .zero, end: .zero, duration: 0)
        private var beganAt: CFTimeInterval = 0
        private var rotation = 0.0
        private var turn = 0.0

        init(marker: Marker, artwork: ChristmasArtwork?) {
            container.opacity = 0
            container.zPosition = marker.kind.depth(subscribed: false)
            container.addSublayer(heading)
            container.addSublayer(label)
            heading.addSublayer(icon)
            icon.bounds.size = CGSize(width: Sprite.width, height: Sprite.width)
            christmasEffect = artwork?.install(marker, icon: icon)
            label.anchorPoint = CGPoint(x: 0, y: 0.5)
            label.position = CGPoint(x: 10, y: 1)
            label.isHidden = true
        }

        func setFocus(_ active: Bool, kind: Marker.Kind, animated: Bool, refresh: Bool, at time: CFTimeInterval) {
            guard active != focused || refresh else { return }
            focused = active
            container.zPosition = active ? Depth.followed : kind.depth(subscribed: subscriptionTitle != nil)
            if christmasEffect != nil {
                halo?.removeFromSuperlayer()
                halo = nil
                // Keep a followed Christmas light or star above other traffic
                // without drawing either the Follow or the Watchlist ring.
                if !active && subscriptionTitle != nil {
                    let ring = ChristmasArtwork.watchRing()
                    container.addSublayer(ring)
                    halo = ring
                }
                return
            }
            guard active || beacon != nil else {
                halo?.removeFromSuperlayer()
                halo = nil
                return
            }
            // Share one wave behind the glyph and any subscription disc.
            let wave = halo ?? CALayer()
            if halo == nil {
                container.insertSublayer(wave, at: 0)
                halo = wave
            }
            wave.name = active ? "SkyAbove.followHalo" : "SkyAbove.subscriptionHalo"
            wave.backgroundColor = active ? MapPainter.locationBlue.ink() : beacon?.color
            let state: MapLayers.Halo = animated ? .pulsing : .steady
            let core = beacon == nil ? MapPainter.locationRadius : SubscriptionBeacon.radius
            state.apply(to: wave, coreRadius: core, at: time)
        }

        func setRotor(_ image: CGImage?) {
            rotor?.removeFromSuperlayer()
            rotor = nil
            guard let image else { return }
            let blades = CALayer()
            blades.bounds = icon.bounds
            blades.position = Sprite.rotorHub
            blades.contents = image
            icon.addSublayer(blades)
            rotor = blades
        }

        func spinRotor(_ enabled: Bool, at time: CFTimeInterval) {
            guard let rotor else { return }
            let key = "transform.rotation.z"
            guard enabled else {
                rotor.removeAnimation(forKey: key)
                return
            }
            // Align the desktop and preview even when the panel opens between samples.
            let spin = CABasicAnimation(keyPath: key)
            spin.fromValue = 0.0
            spin.toValue = -2 * Double.pi
            spin.duration = 0.9
            spin.beginTime = time - time.truncatingRemainder(dividingBy: spin.duration)
            spin.repeatCount = .infinity
            spin.timingFunction = Self.linear
            rotor.add(spin, forKey: key)
        }

        // The label's own opacity still handles collisions. Fading its parent
        // keeps the icon, glow and any visible name on the same clock.
        func setVisible(_ visible: Bool, at time: CFTimeInterval, animated: Bool) {
            let target: Float = visible ? 1 : 0
            leavingAt = visible ? nil : time
            guard animated else {
                container.removeAnimation(forKey: "opacity")
                container.opacity = target
                return
            }
            guard container.opacity != target else { return }
            // A pending collision animation must not bring a hidden name
            // back while its entire group is disappearing.
            if !visible, label.animation(forKey: "opacity") != nil {
                label.opacity = (label.presentation() ?? label).opacity
                label.removeAnimation(forKey: "opacity")
            }
            let current = opacity(of: container, at: time)
            container.opacity = target
            guard current != target else {
                container.removeAnimation(forKey: "opacity")
                return
            }
            animate(container, "opacity", from: current, to: target,
                    duration: fadeDuration * Double(abs(target - current)), at: time)
        }

        // Reversal must start from the interpolated opacity, even when the
        // last frame hasn't reached the presentation layer yet.
        private func opacity(of layer: CALayer, at time: CFTimeInterval) -> Float {
            guard !layer.isHidden else { return 0 }
            guard let fade = layer.animation(forKey: "opacity") as? CABasicAnimation,
                  let from = fade.fromValue as? Float else { return layer.opacity }
            let t = Float(max(0, min(1, (time - fade.beginTime) / fade.duration)))
            return from + (layer.opacity - from) * t
        }

        // A child cannot draw above its parent's siblings. Only lift the label,
        // keeping its local offset and the original start time of any move in progress.
        private func syncHoverAnchor() {
            guard let hoverAnchor else { return }
            hoverAnchor.position = container.position
            hoverAnchor.opacity = container.opacity
            for key in ["position", "opacity"] {
                if let animation = container.animation(forKey: key) {
                    hoverAnchor.add(animation, forKey: key)
                } else {
                    hoverAnchor.removeAnimation(forKey: key)
                }
            }
        }

        func fadeLabel(visible: Bool, at time: CFTimeInterval, animated: Bool) {
            let target: Float = visible ? 1 : 0
            let current = opacity(of: label, at: time)
            if visible, hoverAnchor?.zPosition != Depth.activeLabel {
                // Returning during a crossfade also brings the old label back to the front.
                let anchor = hoverAnchor ?? CALayer()
                container.superlayer?.addSublayer(anchor)
                if hoverAnchor == nil { anchor.addSublayer(label) }
                hoverAnchor = anchor
                syncHoverAnchor()
            }
            hoverAnchor?.zPosition = visible ? Depth.activeLabel : Depth.fadingLabel
            label.isHidden = false
            // Keep the whole badge out of the way until the hover label has finished fading.
            subscriptionCaption?.opacity = 0
            // The path lives in map coordinates but fades with the hover label.
            func fade(_ layer: CALayer) {
                layer.opacity = target
                if animated, current != target {
                    animate(layer, "opacity", from: current, to: target, duration: TrafficHover.fadeDuration, at: time)
                } else {
                    layer.removeAnimation(forKey: "opacity")
                }
            }
            fade(label)
            if let track { fade(track.group) }
        }

        func hideLabel() {
            guard !label.isHidden else { return }
            track?.group.removeFromSuperlayer()
            track = nil
            subscriptionCaption?.opacity = 1
            label.removeAnimation(forKey: "opacity")
            label.isHidden = true
            if let hoverAnchor {
                // A user can visit every icon. Release the bitmap once its
                // fade has finished instead of retaining one card per icon.
                label.contents = nil
                labelContent = nil
                container.addSublayer(label)
                hoverAnchor.removeFromSuperlayer()
                self.hoverAnchor = nil
            }
        }

        func setLabelOpacity(_ values: [Float], at time: CFTimeInterval) {
            label.isHidden = false
            let target = values.last ?? 0
            label.opacity = target
            guard values.contains(where: { $0 != target }) else {
                label.removeAnimation(forKey: "opacity")
                return
            }
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = values
            fade.duration = Tracking.animationInterval
            fade.beginTime = time
            fade.fillMode = .backwards
            fade.timingFunction = Self.linear
            label.add(fade, forKey: "opacity")
        }

        // Core Animation and hover testing use the same linear motion. Keep its
        // endpoints here so every handoff can sample the exact media time
        // without reading and unboxing each layer's outgoing animations.
        func position(at time: CFTimeInterval) -> CGPoint {
            motion.point(after: min(motion.duration, max(0, time - beganAt)))
        }

        func move(to marker: Marker, from previous: CGPoint?, pinned: Bool,
                  at time: CFTimeInterval) -> TrafficLabels.Motion {
            // Keep the selected aircraft's turn animation even though its position is fixed.
            let start = pinned && !marker.centering ? marker.point : (previous ?? marker.point)
            let end = marker.correctedDestination(from: start)

            if marker.duration > 0, start != end {
                let move = Self.movement
                move.fromValue = start
                move.toValue = end
                move.duration = marker.duration
                move.beginTime = time
                container.add(move, forKey: "position")
            } else if motion.duration > 0, motion.start != motion.end {
                container.removeAnimation(forKey: "position")
            }
            if motion.end != end { container.position = end }
            syncHoverAnchor()

            // A new turn can start while the previous one is still in flight.
            // Interpolate its remaining angle on the same clock as position.
            var angle = rotation
            if turn != 0 {
                let progress = min(1, max(0, (time - beganAt) / motion.duration))
                angle -= turn * (1 - progress)
            }
            let delta = (marker.rotation - angle).remainder(dividingBy: 2 * .pi)
            if christmasEffect == nil, previous != nil, marker.kind == .aircraft, abs(delta) > 0.0001 {
                animate(heading, "transform.rotation.z", from: angle, to: angle + delta, duration: marker.duration, at: time)
                turn = delta
            } else if turn != 0 {
                heading.removeAnimation(forKey: "transform.rotation.z")
                turn = 0
            }
            if christmasEffect == nil, rotation != marker.rotation {
                heading.setAffineTransform(CGAffineTransform(rotationAngle: marker.rotation))
                rotation = marker.rotation
            }
            motion = TrafficLabels.Motion(start: start, end: end, duration: marker.duration)
            beganAt = time
            return motion
        }

        private func animate(_ layer: CALayer, _ key: String, from: Any, to: Any, duration: Double, at time: CFTimeInterval) {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.beginTime = time
            animation.fillMode = .backwards
            animation.timingFunction = Self.linear
            layer.add(animation, forKey: key)
        }
    }

    private let layer = CALayer()
    private let scale: Double
    private let colors: (flight: Int, satellite: Int)
    private let lightExplore: Bool
    private let artwork: ChristmasArtwork?
    private let stardust: ChristmasTrails?
    var cityLabels: [CGRect]
    var displayBounds: [CGRect] = []
    private let labelMode: LabelMode
    private var hover = TrafficHover()
    private var captionFrames: [String: CGRect] = [:]
    var hasHoverTargets: Bool { !hover.targets.isEmpty }
    var hoverIsActive: Bool { hover.labels.visible != nil }
    private var objects: [String: ObjectLayers] = [:]
    var trackedIDs: Set<String> { Set(objects.keys) }
    var hasTraffic: Bool { !objects.isEmpty }
    private var fadesEnabled = true
    private var lastUpdate: CFTimeInterval = 0
    private var lastFocus: String?
    private var lastCameraScale: Double?

    func canContinue(focusedID: String?, cameraScale: Double?) -> Bool {
        // Loss temporarily clears the visible focus. Preserve the identity of
        // the last target until the camera is detached or another one is chosen.
        lastCameraScale == cameraScale && (lastFocus == focusedID || (cameraScale != nil && focusedID == nil))
    }
    private var icons: [Marker.Icon: CGImage] = [:]
    private var beaconIcons: [Marker.Icon: CGImage] = [:]
    private lazy var rotorImage = Sprite.helicopterRotor(color: colors.flight, scale: max(scale, 2), lightExplore: lightExplore)
    private lazy var beaconRotor = Sprite.helicopterRotor(color: Self.darkGlyph, scale: max(scale, 2), lightExplore: false)
    private static let darkGlyph = 0x101d29

    private func beaconInk(for kind: Marker.Kind) -> Int {
        // The only dark disc is the blue satellite on light Explore.
        lightExplore && kind == .satellite ? 0xffffff : Self.darkGlyph
    }

    private func beaconIcon(_ icon: Marker.Icon) -> CGImage? {
        if let image = beaconIcons[icon] { return image }
        let image = Sprite.icon(icon, color: beaconInk(for: icon.kind), scale: max(scale, 2), onBeacon: true)
        beaconIcons[icon] = image
        return image
    }

    private func plainIcon(_ icon: Marker.Icon) -> CGImage? {
        if let image = icons[icon] { return image }
        let ink = icon.kind == .satellite ? colors.satellite : colors.flight
        let image = Sprite.icon(icon, color: ink, scale: scale, lightExplore: lightExplore)
        icons[icon] = image
        return image
    }

    init(parent: CALayer, scale: Double, palette: Palette, cityLabels: [CGRect] = [], lightExplore: Bool = false,
         labelMode: LabelMode = .hover, frame: CGRect? = nil, mapToWindow: CGAffineTransform = .identity,
         style: BasemapStyle = .satellite, span: Double = 640) {
        self.cityLabels = cityLabels
        self.labelMode = labelMode
        switch style {
        case .christmas:
            artwork = ChristmasArtwork(preview: labelMode == .preview, span: span)
            stardust = ChristmasTrails(parent: layer, span: span, preview: labelMode == .preview)
            colors = (0xfff4d6, 0xffd475)
        case .explore, .satellite:
            artwork = nil
            stardust = nil
            colors = palette.trafficColors(lightExplore: lightExplore)
        }
        self.lightExplore = lightExplore
        self.scale = scale
        let frame = frame ?? parent.bounds
        layer.bounds = CGRect(origin: .zero, size: frame.size)
        layer.position = CGPoint(x: frame.midX, y: frame.midY).applying(mapToWindow)
        layer.setAffineTransform(mapToWindow)
        layer.masksToBounds = true
        parent.addSublayer(layer)
    }

    func remove() {
        guard fadesEnabled, !objects.isEmpty else {
            layer.removeFromSuperlayer()
            return
        }
        // A new map or preview replaces the whole traffic overlay at once.
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        CATransaction.setAnimationDuration(Self.fadeDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        CATransaction.setCompletionBlock { [self] in
            Task { @MainActor in layer.removeFromSuperlayer() }
        }
        layer.name = Self.outgoingLayerName
        layer.opacity = 0
        CATransaction.commit()
    }

    private func retireMissing(from active: Set<String>, at now: CFTimeInterval) {
        let missing = objects.compactMap { id, item in
            !active.contains(id) && (!fadesEnabled || item.leavingAt == nil) ? id : nil
        }
        retire(missing, at: now)
    }

    private func retire(_ missing: [String], at now: CFTimeInterval) {
        guard !missing.isEmpty else { return }
        guard fadesEnabled else {
            for id in missing {
                let item = objects.removeValue(forKey: id)
                item?.hideLabel()
                item?.container.removeFromSuperlayer()
            }
            return
        }
        // There may be no next tick when both feeds are switched off. Only
        // retire this batch if the objects haven't returned in the meantime.
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                for id in missing where self.objects[id]?.leavingAt == now {
                    self.objects.removeValue(forKey: id)?.container.removeFromSuperlayer()
                }
            }
        }
        for id in missing { objects[id]?.setVisible(false, at: now, animated: true) }
        CATransaction.commit()
    }

    private func updateSubscription(_ marker: Marker, item: ObjectLayers) {
        guard marker.subscriptionLabel != item.subscriptionTitle else { return }
        item.subscriptionTitle = marker.subscriptionLabel
        guard artwork == nil else { return }
        let subscribed = marker.subscriptionLabel != nil
        let color = marker.kind == .aircraft ? colors.flight : colors.satellite
        if subscribed && item.beacon == nil {
            item.beacon = SubscriptionBeacon(color: color.ink(), in: item.container, below: item.heading)
        } else if !subscribed {
            item.beacon?.remove()
            item.beacon = nil
        }
        item.subscriptionCaption?.removeFromSuperlayer()
        item.subscriptionCaption = nil
        guard labelMode == .hover, let title = marker.subscriptionLabel,
              let image = Sprite.label(title, color: beaconInk(for: marker.kind), scale: scale, onBadge: true) else { return }
        let caption = CALayer()
        caption.name = "SkyAbove.subscriptionCaption"
        caption.contents = image
        caption.anchorPoint = CGPoint(x: 0, y: 0.5)
        caption.bounds.size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        caption.backgroundColor = color.ink()
        caption.cornerRadius = 5
        caption.shadowColor = 0x050f19.ink()
        caption.shadowOpacity = 0.32
        caption.shadowRadius = 1
        caption.shadowOffset = CGSize(width: 0, height: -0.75)
        caption.shadowPath = CGPath(roundedRect: caption.bounds, cornerWidth: caption.cornerRadius,
                                    cornerHeight: caption.cornerRadius, transform: nil)
        // A subscription can change while the normal name is visible or fading.
        if !item.label.isHidden { caption.opacity = 0 }
        item.container.addSublayer(caption)
        item.subscriptionCaption = caption
    }

    private func placeSubscriptions(_ targets: [TrafficHover.Target]) {
        let layout = HoverLayout(bounds: layer.bounds, cities: cityLabels, targets: targets, displayBounds: displayBounds)
        for target in targets where target.subscribed {
            guard let item = objects[target.id], let caption = item.subscriptionCaption else { continue }
            let motion = target.motion
            let placement = layout.placement(for: caption.bounds.size, at: motion.start, movingTo: motion.end,
                                             avoiding: item.track?.path, captions: captionFrames.values)
            caption.position = placement.offset
            let frame = caption.frame
            captionFrames[target.id] = frame.offsetBy(dx: motion.start.x, dy: motion.start.y)
                .union(frame.offsetBy(dx: motion.end.x, dy: motion.end.y)).insetBy(dx: -3, dy: -3)
        }
    }

    private func canResume(at now: CFTimeInterval) -> Bool {
        let window = lastCameraScale == nil ? 2 * Tracking.animationInterval : Tracking.followContinuityWindow
        return now >= lastUpdate && now - lastUpdate < window
    }

    func collectPositions(at mediaTime: CFTimeInterval, into starts: inout [String: CGPoint]) {
        let now = layer.convertTime(mediaTime, from: nil)
        guard canResume(at: now) else { return }
        for (id, object) in objects where object.leavingAt == nil && starts[id] == nil {
            starts[id] = object.position(at: now)
        }
    }

    // Preview taps use the same interpolated positions as hover. Ignore
    // retiring icons and prefer the uppermost icon when two centers coincide.
    func nearestID(to point: CGPoint, radius: CGFloat, at time: CFTimeInterval = CACurrentMediaTime()) -> String? {
        let now = layer.convertTime(time, from: nil)
        var nearest: String?
        var best = radius
        var depth: CGFloat = -1
        for (id, item) in objects where item.leavingAt == nil {
            let position = item.position(at: now)
            let distance = hypot(position.x - point.x, position.y - point.y)
            if distance < best || (distance == best && item.container.zPosition > depth) {
                nearest = id
                best = distance
                depth = item.container.zPosition
            }
        }
        return nearest
    }

    /// Return only centers inside this viewport for the settings panel counts.
    @discardableResult
    func update(_ markers: [Marker], labels: Bool, fadeChanges: Bool = true, restoring: Bool = false,
                at mediaTime: CFTimeInterval = CACurrentMediaTime(),
                sharedStarts: [String: CGPoint]? = nil, focusedID: String? = nil,
                artworkCamera: ArtworkCamera? = nil) -> [Marker] {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // The motion preference also controls rotors and halos on stationary samples.
        let motionChanged = fadesEnabled != fadeChanges
        fadesEnabled = fadeChanges
        // A disconnect can interrupt a crossfade between two maps. Clear
        // outgoing overlays as well as the current icons in this transaction.
        if markers.isEmpty && !fadeChanges {
            for sibling in layer.superlayer?.sublayers ?? [] where sibling.name == Self.outgoingLayerName {
                sibling.removeFromSuperlayer()
            }
        }
        let bounds = layer.bounds
        func inDisplay(_ point: CGPoint) -> Bool {
            displayBounds.isEmpty ? bounds.contains(point) : displayBounds.contains { $0.contains(point) }
        }
        // Most desktop samples were already clipped during projection. A
        // cropped preview or an exiting icon still needs a filtered array.
        let inView = markers.allSatisfy { inDisplay($0.point) } ? markers : markers.filter { inDisplay($0.point) }
        let hasCaptions = artwork == nil && labelMode == .hover && inView.contains { $0.subscriptionLabel != nil }
        // Append only previously visible icons past the edge so they can finish
        // moving out of view without changing the indices used for labels.
        var drawable = inView
        if inView.count != markers.count {
            for marker in markers where !inDisplay(marker.point) {
                if let item = objects[marker.id], item.leavingAt == nil { drawable.append(marker) }
            }
        }
        captionFrames.removeAll(keepingCapacity: true)
        let previousLabels = hover.labels
        let now = layer.convertTime(mediaTime, from: nil)
        // Restore the overlay in one transaction, already moving at current positions.
        if restoring && fadeChanges && !drawable.isEmpty {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            fade.beginTime = now
            fade.fillMode = .backwards
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "restore")
        } else if !fadeChanges {
            layer.removeAnimation(forKey: "restore")
        }
        if !labels {
            hover = TrafficHover()
            applyHoverLabels(previously: previousLabels, at: now)
        }
        let active = Set(drawable.map(\.id))
        retireMissing(from: active, at: now)
        // A hidden preview can miss many samples. Restart on the current track.
        let consecutive = canResume(at: now)
        // Retained positions are valid through polls and buffer refreshes,
        // but picking a different target changes the coordinate space.
        let cameraScale = markers.first?.cameraScale ?? artworkCamera?.next.pointsPerKM
        let entering = markers.first?.centering == true && (lastCameraScale == nil || lastCameraScale == cameraScale)
        let sameView = entering || canContinue(focusedID: focusedID, cameraScale: cameraScale)
        let canJoin = sameView || objects.isEmpty || restoring
        stardust?.begin(at: now, camera: artworkCamera, animated: fadeChanges,
                        reset: !sameView || restoring || !consecutive, active: active)
        // A missing signal unpins the icon, but does not change the identity
        // of this viewport. A different target still starts a new view.
        if focusedID != nil || cameraScale == nil { lastFocus = focusedID }
        lastCameraScale = cameraScale
        lastUpdate = now
        var motions = [TrafficLabels.Motion]()
        var items = [(layers: ObjectLayers, initial: Float?, index: Int)]()
        var targets = [TrafficHover.Target]()
        if labelMode == .hover, labels || hasCaptions { targets.reserveCapacity(inView.count) }
        // Keep newly arriving satellites under both labels in offline renders, too.
        let firstOverlay = hover.labels == .init() ? nil : layer.sublayers?.first { $0.zPosition >= Depth.fadingLabel }
        for (index, marker) in drawable.enumerated() {
            let exiting = index >= inView.count
            let item: ObjectLayers
            var previous: CGPoint?
            let existing = objects[marker.id]
            if marker.duration > 0, canJoin {
                let position = sharedStarts?[marker.id] ?? (sameView && consecutive ? existing?.position(at: now) : nil)
                if let position, hypot(position.x - marker.point.x, position.y - marker.point.y) < Tracking.positionResetDistance ||
                    (exiting && marker.kind == .satellite) {
                    previous = position
                }
            }
            if let existing {
                item = existing
                if exiting {
                    // A fast pass can clear the entire sprite in one tick.
                    // Test the displayed position, not the next endpoint.
                    item.hideLabel()
                    let icon = (previous ?? marker.point).box(item.outerRadius)
                    guard bounds.intersects(icon), displayBounds.isEmpty || displayBounds.contains(where: { $0.intersects(icon) }) else {
                        // A star or bulb's glow can still extend into view.
                        if artwork != nil && fadeChanges {
                            retire([marker.id], at: now)
                            continue
                        }
                        objects.removeValue(forKey: marker.id)?.container.removeFromSuperlayer()
                        continue
                    }
                }
            } else {
                item = ObjectLayers(marker: marker, artwork: artwork)
                objects[marker.id] = item
                // Offline snapshots render in sublayer order, ignoring zPosition.
                if marker.kind == .aircraft {
                    layer.insertSublayer(item.container, at: 0)
                } else if let firstOverlay {
                    layer.insertSublayer(item.container, below: firstOverlay)
                } else {
                    layer.addSublayer(item.container)
                }
            }
            // Later reports can identify an existing track. Keep its motion and fade intact.
            if item.symbol == nil || item.leavingAt != nil || (motionChanged && !fadeChanges) {
                let joining = sharedStarts != nil && previous != nil && item.symbol == nil
                item.setVisible(true, at: now, animated: fadeChanges && !restoring && !joining)
            }
            let subscribed = marker.subscriptionLabel != nil
            let subscriptionChanged = subscribed != (item.subscriptionTitle != nil)
            let symbolChanged = item.symbol != marker.icon || subscriptionChanged
            if let effect = item.christmasEffect {
                if item.symbol == nil || motionChanged {
                    ChristmasArtwork.setMotion(fadeChanges, on: effect, id: marker.id, at: now)
                }
                item.symbol = marker.icon
            } else if symbolChanged {
                item.symbol = marker.icon
                item.icon.contents = subscribed ? beaconIcon(marker.icon) : plainIcon(marker.icon)
                item.setRotor(marker.icon == .helicopter ? (subscribed ? beaconRotor : rotorImage) : nil)
            }
            if artwork == nil, marker.icon == .helicopter, symbolChanged || motionChanged {
                item.spinRotor(fadeChanges, at: now)
            }
            let focused = marker.id == focusedID
            let motion = item.move(to: marker, from: previous, pinned: focused, at: now)
            updateSubscription(marker, item: item)
            item.setFocus(focused, kind: marker.kind, animated: fadeChanges,
                          refresh: subscriptionChanged || (motionChanged && (subscribed || focused)), at: now)
            item.subscriptionCaption?.isHidden = exiting && !bounds.intersects(motion.start.box(SubscriptionBeacon.radius))
            if marker.kind == .satellite {
                stardust?.emit(marker, motion: motion)
            }
            if exiting { continue }
            guard labels || hasCaptions else {
                item.hideLabel()
                continue
            }
            if labelMode == .hover {
                // Refresh only an existing hover path, including its hold and fade.
                if let track = item.track, let path = marker.groundTrack?(motion) {
                    track.update(path, at: now)
                }
                targets.append(.init(id: marker.id, kind: marker.kind, label: marker.hoverDetails,
                                     motion: motion, groundTrack: marker.groundTrack, subscribed: item.subscriptionTitle != nil))
                continue
            }
            motions.append(motion)
            let initial = previous == nil || item.label.isHidden ? nil : (item.label.presentation() ?? item.label).opacity
            items.append((item, initial, index))
        }

        stardust?.finish()
        if hasCaptions { placeSubscriptions(targets) }
        guard labels else { return inView }
        if labelMode == .hover {
            hover.refresh(targets, at: now, animated: fadeChanges) { objects[$0]?.track?.hitArea(at: now) }
            applyHoverLabels(previously: previousLabels, at: now)
            return inView
        }
        var layout = TrafficLabels(bounds: layer.bounds, cityLabels: cityLabels, motions: motions)
        // Give existing labels the first chance to keep their space during a crossing.
        let order = items.indices.filter { items[$0].initial != nil }
            + items.indices.filter { items[$0].initial == nil }
        for index in order {
            let (item, initial, source) = items[index]
            let marker = inView[source]
            if item.labelContent != .text(marker.label) {
                let ink = marker.kind == .aircraft ? colors.flight : colors.satellite
                // Static exports fit several captions at once. A single
                // hovered satellite can use its full catalog name.
                let caption = String(marker.label.prefix(20))
                guard let image = Sprite.label(caption, color: ink, scale: scale, lightExplore: lightExplore,
                                               kind: marker.kind) else {
                    item.hideLabel()
                    continue
                }
                item.label.contents = image
                item.label.bounds.size = CGSize(width: Double(image.width) / scale, height: 20)
                item.labelContent = .text(marker.label)
            }
            guard let values = layout.place(index, width: item.label.bounds.width, initial: initial) else {
                item.hideLabel()
                continue
            }
            item.setLabelOpacity(values, at: now)
        }
        return inView
    }

    /// Schedule the next dwell or hide deadline on the existing pointer sampler.
    @discardableResult
    func updateHover(_ point: CGPoint?, at mediaTime: CFTimeInterval = CACurrentMediaTime(),
                     exposed: () -> Bool = { true }) -> TimeInterval? {
        guard hasHoverTargets else { return nil }
        let now = layer.convertTime(mediaTime, from: nil)
        let previous = hover.labels
        let remaining = hover.move(to: point, at: now, animated: fadesEnabled,
                                   trackArea: { objects[$0]?.track?.hitArea(at: now) }, exposed: exposed)
        guard previous != hover.labels else { return remaining }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyHoverLabels(previously: previous, at: now)
        CATransaction.commit()
        return remaining
    }

    private func applyHoverLabels(previously previous: TrafficHover.Labels, at time: CFTimeInterval) {
        let labels = hover.labels
        for id in [previous.visible, previous.fading].compactMap({ $0 })
            where id != labels.visible && id != labels.fading {
            objects[id]?.hideLabel()
        }
        if let id = labels.fading, id != previous.fading {
            objects[id]?.fadeLabel(visible: false, at: hover.fadeStart, animated: fadesEnabled)
        }
        guard let id = labels.visible, let item = objects[id],
              let target = hover.targets.first(where: { $0.id == id }) else { return }
        if item.labelContent != target.label {
            let image = switch target.kind {
            case .aircraft:
                Sprite.hoverLabel(target.label.text, color: colors.flight, scale: scale, lightExplore: lightExplore)
            case .satellite:
                Sprite.label(target.label.text, color: colors.satellite, scale: scale, lightExplore: lightExplore)
            }
            guard let image else {
                item.hideLabel()
                return
            }
            item.label.contents = image
            item.label.bounds.size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
            item.labelContent = target.label
        }
        if item.track == nil, let path = target.groundTrack?(target.motion) {
            let track = SatelliteTrackLayer(parent: layer, scale: scale, color: colors.satellite,
                                            lightExplore: lightExplore)
            track.update(path, at: lastUpdate)
            item.track = track
        }
        let layout = HoverLayout(bounds: layer.bounds, cities: cityLabels, targets: hover.targets,
                                 displayBounds: displayBounds)
        // A satellite keeps the same name. Prefer its current offset unless the track or another label needs it.
        let preferredOffset = target.kind == .satellite ? item.subscriptionCaption?.position : nil
        let placement = layout.placement(for: item.label.bounds.size, at: hover.position(of: target, at: time),
                                         movingTo: target.motion.end, avoiding: item.track?.path,
                                         captions: captionFrames.compactMap { $0.key == id ? nil : $0.value },
                                         preferredOffset: preferredOffset)
        item.label.position = placement.offset
        if target.kind == .satellite {
            // A same-color icon can show through a satellite name even when the text is on top.
            item.label.backgroundColor = placement.overlapsContent ? Sprite.hoverBackground(lightExplore: lightExplore) : nil
            item.label.cornerRadius = 6
        }
        if id != previous.visible || item.label.isHidden || !fadesEnabled {
            item.fadeLabel(visible: true, at: time, animated: fadesEnabled)
        }
    }
}
