import AppKit

/// The wallpaper and preview each own a layer tree. Keep the outgoing tree in
/// place until its replacement fills the view, even during a change of scale.
@MainActor
final class MapTransition {
    private(set) var map = MapLayers()
    private(set) var waiting = false
    private var preparation: Task<Void, Never>?
    private weak var frost: CALayer?
    private var frostedAt: CFTimeInterval = 0
    private var dark = false

    private static let soften = 0.55
    private static let hold = 0.10
    private static let reveal = 0.8

    // While loading, the frost sits on the map. After a swap, the entire
    // outgoing tree (including its shade and crop) is the cover that fades.
    private var cover: CALayer? {
        guard let frost, let source = frost.superlayer else { return nil }
        if source === map.layer { return frost }
        guard let parent = map.layer.superlayer, source.superlayer === parent else { return nil }
        return source
    }

    func setDarkMode(_ dark: Bool) {
        self.dark = dark
        map.setDarkMode(dark)
    }

    func wait(over artwork: MapArtwork) {
        guard !waiting, map.artworkID == artwork.id else { return }
        waiting = true
        preparation?.cancel()
        if let cover {
            // Reverse the actual on-screen fade instead of exposing an
            // intermediate destination or generating a second glass image.
            soften(cover, from: Self.visibleOpacity(of: cover))
            return
        }
        frostedAt = 0
        preparation = Task { [weak self, image = artwork.background] in
            // Most cache hits (and some MapKit requests) need only a dissolve.
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            guard let image = await FrostedMap.render(image), !Task.isCancelled, let self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let glass = map.addFrost(image)
            frost = glass
            soften(glass, from: 0)
            CATransaction.commit()
        }
    }

    // A resolution change may replace the window during either half of a
    // transition. Keep the outgoing pixels and the original animation clock.
    func continueTransition(from previous: MapTransition) {
        guard map.artworkID == previous.map.artworkID else { return }
        let old = previous.cover
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let source = previous.map.layer.superlayer, let parent = map.layer.superlayer, source !== parent {
            var below = map.layer
            for layer in source.sublayers ?? [] where layer.name == "SkyAbove.outgoingMap" {
                if parent.bounds.size != source.bounds.size, !layer.bounds.isEmpty {
                    let scale = max(parent.bounds.width / layer.bounds.width, parent.bounds.height / layer.bounds.height)
                    layer.removeAnimation(forKey: "follow")
                    layer.position = CGPoint(x: parent.bounds.midX, y: parent.bounds.midY)
                    layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
                }
                parent.insertSublayer(layer, above: below)
                below = layer
            }
        }
        guard previous.waiting, let old, let contents = previous.frost?.contents else { return }
        guard waiting else {
            if old !== previous.frost {
                Self.fade(old, from: Self.visibleOpacity(of: old), to: 0, at: CACurrentMediaTime(), duration: Self.reveal)
            }
            return
        }
        preparation?.cancel()
        preparation = nil
        frostedAt = previous.frostedAt
        if old !== previous.frost {
            frost = previous.frost
            return
        }
        let glass = map.addFrost(contents)
        frost = glass
        if let fade = old.animation(forKey: "mapFade") {
            glass.add(fade, forKey: "mapFade")
        }
    }

    private func soften(_ layer: CALayer, from opacity: Float) {
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.soften * Double(1 - opacity)
        let now = CACurrentMediaTime()
        frostedAt = max(frostedAt, now + duration)
        Self.fade(layer, from: opacity, to: 1, at: now, duration: duration)
    }

    private static func visibleOpacity(of layer: CALayer) -> Float {
        if let visible = layer.presentation() { return visible.opacity }
        // A second request can arrive before Core Animation commits the first.
        let animation = layer.animation(forKey: "mapFade")
        let initial = (animation as? CABasicAnimation)?.fromValue ?? (animation as? CAKeyframeAnimation)?.values?.first
        return (initial as? NSNumber)?.floatValue ?? layer.opacity
    }

    /// Seamless updates are overscan replacements in a moving follow camera.
    /// They must not restart the map animation on every buffer refill.
    func display(_ artwork: MapArtwork, seamless: Bool = false) {
        let changed = map.artworkID != artwork.id
        guard changed || waiting else { return }
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let dissolve = changed && animated && (waiting || !seamless)
        let glass = waiting ? cover : nil
        waiting = false
        preparation?.cancel()
        preparation = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard dissolve, map.artworkID != nil, let parent = map.layer.superlayer else {
            if let glass, !changed && animated {
                Self.fade(glass, from: Self.visibleOpacity(of: glass), to: 0,
                          at: CACurrentMediaTime(), duration: Self.reveal)
            } else {
                glass?.removeFromSuperlayer()
            }
            map.setMap(artwork)
            return
        }

        let old = map.layer
        old.name = "SkyAbove.outgoingMap"
        old.zPosition = 1
        old.allowsGroupOpacity = true
        if let glass, glass === frost, glass.opacity == 1, glass.animation(forKey: "mapFade") == nil {
            // An opaque, settled thumbnail already covers every pixel. Release
            // the hidden full-resolution bitmap and its labels before fading.
            old.contents = nil
            old.sublayers = [glass]
        }
        map = MapLayers()
        map.setDarkMode(dark)
        map.setMap(artwork)
        parent.insertSublayer(map.layer, below: old)
        let now = CACurrentMediaTime()
        // Keep exactly the same frosted pixels across the swap. Dissolving
        // between two blurred maps still changes large areas of light and dark.
        let start = glass == nil ? now : max(now, frostedAt) + Self.hold
        if let glass, glass !== frost {
            // A new destination arrived during the previous reveal. Retire the
            // intermediate image only once the original glass is opaque again.
            Self.fade(old, from: 1, to: 0, at: start - Self.hold, duration: Self.hold)
            Self.fade(glass, from: Self.visibleOpacity(of: glass), to: 0, at: start, duration: Self.reveal)
        } else {
            Self.fade(old, from: 1, to: 0, at: start, duration: Self.reveal)
        }
    }

    // Only fade the top image. Fading both maps at once would expose the window
    // background. Each completion removes its own layer unless it was reversed.
    private static func fade(_ layer: CALayer, from: Float, to: Float, at start: CFTimeInterval,
                             duration: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if to == 0 {
            CATransaction.setCompletionBlock {
                Task { @MainActor in
                    if layer.opacity == 0 && layer.animation(forKey: "mapFade") == nil {
                        layer.removeFromSuperlayer()
                    }
                }
            }
        }
        layer.opacity = to
        if duration > 0 {
            let fade: CAPropertyAnimation
            let easing = CAMediaTimingFunction(name: .easeInEaseOut)
            let now = CACurrentMediaTime()
            let lead = start - now
            if to == 0, from < 1, lead > Self.hold {
                // An immediate cache hit can interrupt the return to full
                // frost. Finish the rise continuously before revealing again.
                let sequence = CAKeyframeAnimation(keyPath: "opacity")
                let total = lead + duration
                sequence.values = [from, 1, 1, 0]
                sequence.keyTimes = [0, NSNumber(value: (lead - Self.hold) / total), NSNumber(value: lead / total), 1]
                sequence.timingFunctions = [easing, .init(name: .linear), easing]
                sequence.duration = total
                sequence.beginTime = layer.convertTime(now, from: nil)
                fade = sequence
            } else {
                let ramp = CABasicAnimation(keyPath: "opacity")
                ramp.fromValue = from
                ramp.toValue = to
                ramp.duration = duration
                ramp.timingFunction = easing
                ramp.beginTime = layer.convertTime(start, from: nil)
                fade = ramp
            }
            fade.fillMode = .backwards
            layer.add(fade, forKey: "mapFade")
        } else {
            layer.removeAnimation(forKey: "mapFade")
        }
        CATransaction.commit()
    }

    func clear() {
        preparation?.cancel()
        preparation = nil
        waiting = false
        frost = nil
        for layer in map.layer.superlayer?.sublayers ?? [] where layer.name == "SkyAbove.outgoingMap" {
            layer.removeFromSuperlayer()
        }
        map.clear()
    }
}
