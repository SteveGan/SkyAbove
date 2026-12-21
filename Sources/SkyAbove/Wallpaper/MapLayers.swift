import AppKit

@MainActor
final class MapLayers {
    enum Halo { case hidden, steady, pulsing }

    let layer = CALayer()
    private(set) var artworkID: UUID?
    private let satelliteShade = CALayer()
    private weak var frostedShade: CALayer?
    private let location = CALayer()
    private let halo = CALayer()
    private var haloState = Halo.hidden
    private var evergreen: CGImage?
    private var evergreenTiles: CALayer?
    private var evergreenMotion: EvergreenMotion?
    private var bokeh: ChristmasBokeh?

    init() {
        layer.masksToBounds = true
        satelliteShade.backgroundColor = 0x061324.ink(0.20)
        satelliteShade.isHidden = true
        halo.backgroundColor = MapPainter.locationBlue.ink()
        halo.opacity = 0
    }

    func setMap(_ artwork: MapArtwork) {
        guard artworkID != artwork.id else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bokeh = nil
        artworkID = artwork.id
        evergreen = artwork.style == .christmas ? artwork.background : nil
        evergreenTiles = nil
        evergreenMotion = nil
        layer.bounds = CGRect(origin: .zero, size: artwork.size)
        layer.contents = artwork.background
        layer.sublayers = artwork.annotations.map { item in
            let sprite = CALayer()
            sprite.frame = item.frame
            sprite.contents = item.image
            // The location is the only annotation without a city label.
            guard item.labelBounds == nil else { return sprite }
            location.bounds = CGRect(origin: .zero, size: item.frame.size)
            location.position = CGPoint(x: item.frame.midX, y: item.frame.midY)
            sprite.frame = location.bounds
            halo.position = CGPoint(x: location.bounds.midX, y: location.bounds.midY)
            location.sublayers = [halo, sprite]
            return location
        }
        if location.superlayer == nil { setHalo(.hidden) }
        // MapKit supplies the same satellite photo in both appearances.
        // Shade only the photo, beneath city names, the dot and live traffic.
        if artwork.style == .satellite {
            satelliteShade.frame = layer.bounds
            layer.insertSublayer(satelliteShade, at: 0)
        }
        CATransaction.commit()
    }

    func setDarkMode(_ dark: Bool) {
        satelliteShade.isHidden = !dark
        frostedShade?.isHidden = !dark
    }

    func addFrost(_ contents: Any) -> CALayer {
        let frost = CALayer()
        frost.name = "SkyAbove.mapFrost"
        frost.frame = layer.bounds
        frost.contents = contents
        if satelliteShade.superlayer === layer {
            let shade = CALayer()
            shade.frame = frost.bounds
            shade.backgroundColor = satelliteShade.backgroundColor
            shade.isHidden = satelliteShade.isHidden
            frost.addSublayer(shade)
            frostedShade = shade
        }
        layer.addSublayer(frost)
        return frost
    }

    // The preview scales the map to fit, but the dot should scale like the icons.
    func setMapScale(_ scale: CGFloat) {
        layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        location.setAffineTransform(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    }

    // Use the same animation endpoints, start time and linear interpolation
    // as the icons. The panel supplies an additional aspect-fill transform.
    func pan(_ motion: MapMotion, toDisplay: CGAffineTransform) {
        guard !layer.bounds.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        location.isHidden = true
        setHalo(.hidden)
        func transform(for frame: CGRect) -> CATransform3D {
            let rect = frame.applying(toDisplay)
            let translation = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            return CATransform3DMakeAffineTransform(translation.scaledBy(
                x: rect.width / layer.bounds.width, y: rect.height / layer.bounds.height))
        }
        layer.position = .zero
        layer.transform = transform(for: motion.end)
        guard motion.start != motion.end else {
            layer.removeAnimation(forKey: "follow")
            return
        }
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = NSValue(caTransform3D: transform(for: motion.start))
        move.toValue = NSValue(caTransform3D: layer.transform)
        move.duration = Tracking.animationInterval
        move.beginTime = layer.convertTime(motion.time, from: nil)
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        layer.add(move, forKey: "follow")
    }

    // Keep the lights above the scrolling tiles but below any transition
    // frost. Preview and desktop use the same artwork coordinates and seed.
    func setBokeh(animated: Bool, delay: CFTimeInterval = 0) {
        guard evergreen != nil, let artworkID, !layer.bounds.isEmpty else { return }
        if let bokeh, bokeh.animated == animated, bokeh.layer.beginTime == delay { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        removeBokeh()
        let seed = animated ? ChristmasArtwork.seed(artworkID.uuidString) : 241225
        let field = ChristmasBokeh(size: layer.bounds.size, seed: seed, animated: animated)
        field.layer.beginTime = delay
        layer.insertSublayer(field.layer, at: evergreenTiles == nil ? 0 : 1)
        field.start()
        bokeh = field
    }

    func removeBokeh() {
        bokeh?.layer.removeFromSuperlayer()
        bokeh = nil
    }

    // A covered display can still supply the selected preview's camera. Keep
    // its phase in artwork coordinates without scheduling any desktop work.
    @discardableResult
    func panEvergreen(camera: ArtworkCamera?, at time: CFTimeInterval, animated: Bool,
                      covered: Bool = false) -> EvergreenMotion? {
        guard evergreen != nil, let artworkID else { return nil }
        let motion = camera.map {
            EvergreenMotion(artworkID: artworkID, camera: $0, previous: evergreenMotion,
                            time: time, localTime: layer.convertTime(time, from: nil), animated: animated)
        }
        evergreenMotion = motion
        panEvergreen(covered ? nil : motion)
        return motion
    }

    // Display a sample or remove the tiles. Hiding a covered desktop leaves
    // the previous camera sample available for a still-visible preview.
    func panEvergreen(_ motion: EvergreenMotion?) {
        guard let evergreen else { return }
        let needsTiles = motion?.artworkID == artworkID && (motion?.start != .zero || motion?.end != .zero)
        guard needsTiles || evergreenTiles != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard needsTiles, let motion else {
            evergreenTiles?.removeAnimation(forKey: "pan")
            evergreenTiles?.removeFromSuperlayer()
            evergreenTiles = nil
            layer.contents = evergreen
            return
        }
        if evergreenTiles == nil {
            let tiles = EvergreenMotion.tiles(for: evergreen, in: layer.bounds)
            layer.contents = nil
            // The frosted transition, if present, stays above the tiles.
            layer.insertSublayer(tiles, at: 0)
            evergreenTiles = tiles
        }
        if let evergreenTiles { motion.apply(to: evergreenTiles) }
    }

    func endPan() {
        evergreenMotion = nil
        panEvergreen(nil)
        location.isHidden = false
        layer.removeAnimation(forKey: "follow")
    }

    func setHalo(_ state: Halo) {
        guard artworkID != nil, state != haloState, state == .hidden || location.superlayer != nil else { return }
        haloState = state
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let now = halo.convertTime(CACurrentMediaTime(), from: nil)
        state.apply(to: halo, coreRadius: MapPainter.locationRadius, at: now)
    }

    func clear() {
        setHalo(.hidden)
        guard artworkID != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bokeh = nil
        artworkID = nil
        evergreen = nil
        evergreenTiles = nil
        evergreenMotion = nil
        layer.contents = nil
        layer.sublayers = nil
        location.sublayers = nil
        CATransaction.commit()
    }
}

extension MapLayers.Halo {
    /// Location and subscription markers share a clock and the same outward travel.
    @MainActor
    func apply(to halo: CALayer, coreRadius: CGFloat, at time: CFTimeInterval) {
        halo.removeAnimation(forKey: "pulse")
        halo.opacity = self == .steady ? 0.22 : 0
        let radius = coreRadius + (self == .steady ? 8 : 18)
        halo.bounds.size = CGSize(width: 2 * radius, height: 2 * radius)
        halo.cornerRadius = radius
        guard self == .pulsing else { return }

        // Keep the pulse affine so offline renders and the window compositor agree.
        let scale = coreRadius / radius
        let expand = CABasicAnimation(keyPath: "transform")
        expand.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(scale, scale, 1))
        expand.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        expand.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.42
        fade.toValue = 0
        let pulse = CAAnimationGroup()
        pulse.duration = 2.5
        pulse.beginTime = time
        pulse.timeOffset = time.truncatingRemainder(dividingBy: pulse.duration)
        expand.duration = pulse.duration
        fade.duration = pulse.duration
        pulse.animations = [expand, fade]
        pulse.repeatCount = .infinity
        halo.add(pulse, forKey: "pulse")
    }
}
