import SwiftUI

/// A second, smaller view of the selected display's markers. Shares the
/// desktop's inputs and clock and never starts its own network requests.
struct PreviewOverlay: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> Viewport {
        let view = Viewport()
        view.suspended = !model.panelVisible
        model.preview = view
        return view
    }

    func updateNSView(_ view: Viewport, context: Context) {
        view.syncMap(model)
    }

    final class Viewport: NSView {
        var suspended = false
        private let content = CALayer()
        private let transition = MapTransition()
        private var mapLayers: MapLayers { transition.map }
        private var displayID: String?
        private var traffic: TrafficLayer?
        var trackedIDs: Set<String> { window?.isVisible == true ? (traffic?.trackedIDs ?? []) : [] }
        private var palette: Palette?
        private var lightExplore = false
        private var style: BasemapStyle = .satellite
        private var span = 640.0
        private var fadeChanges = true
        private var latest = [Marker]()
        private var focusedID: String?
        private var source = CGSize.zero
        private var motion: MapMotion?
        private var artworkCamera: ArtworkCamera?
        private var artworkTime: CFTimeInterval?
        private let magnification = 0.60

        func syncMap(_ model: AppModel) {
            configure(palette: model.settings.palette, lightExplore: model.previewMap?.lightExplore == true,
                      style: model.previewMap?.style ?? model.settings.mapStyle, span: Double(model.settings.span))
            display(model.previewMap, dark: model.isDark, motion: model.previewMotion,
                    waiting: model.previewWaiting && !suspended, displayID: model.selectedDisplayID)
            setHalo(model.followTarget == nil && !model.previewIsPlaceholder ? model.locationHalo : .hidden)
        }

        func configure(palette newPalette: Palette, lightExplore: Bool, style: BasemapStyle = .satellite,
                       span: Double = 640) {
            if palette != newPalette || self.lightExplore != lightExplore || self.style != style ||
                (style.isAbstract && self.span != span) {
                palette = newPalette
                self.lightExplore = lightExplore
                self.style = style
                self.span = span
                if layer == nil {
                    layer = CALayer()
                    wantsLayer = true
                }
                if content.superlayer == nil {
                    layer?.addSublayer(content)
                    content.addSublayer(mapLayers.layer)
                }
                traffic?.remove()
                traffic = nil
                needsLayout = true
            }
        }

        func display(_ map: MapArtwork?, dark: Bool = false, motion: MapMotion? = nil,
                     waiting: Bool = false, displayID: String? = nil) {
            let wasPanning = self.motion != nil
            guard let map else {
                transition.clear()
                self.motion = nil
                clearTraffic()
                source = .zero
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            transition.setDarkMode(dark)
            let changed = mapLayers.artworkID != map.id
            if changed || !waiting {
                let refill = wasPanning && motion != nil && self.displayID == displayID
                transition.display(map, seamless: refill || suspended)
            }
            self.displayID = displayID
            if waiting {
                transition.wait(over: map)
                if !changed && motion == nil { return }
            }
            self.motion = motion
            if let motion {
                pan(motion)
            } else if changed || wasPanning || source != map.size {
                mapLayers.endPan()
                source = map.size
                fitMap()
            }
        }

        func retireTraffic() {
            guard !latest.isEmpty || artworkTime != nil else { return }
            latest = []
            artworkCamera = nil
            artworkTime = nil
            traffic?.remove()
            traffic = nil
            needsLayout = true
        }

        func clearTraffic() {
            latest = []
            artworkCamera = nil
            artworkTime = nil
            mapLayers.setHalo(.hidden)
            mapLayers.panEvergreen(nil)
            mapLayers.removeBokeh()
            traffic?.update([], labels: false, fadeChanges: false)
        }

        func showEvergreen(_ motion: EvergreenMotion?, animateBokeh: Bool, delay: CFTimeInterval) {
            guard style == .christmas, !suspended else { return }
            mapLayers.panEvergreen(motion)
            mapLayers.setBokeh(animated: animateBokeh, delay: delay)
        }

        func setHalo(_ state: MapLayers.Halo) {
            mapLayers.setHalo(suspended ? .hidden : state)
        }

        func pan(_ motion: MapMotion) {
            self.motion = motion
            source = motion.size
            fitMap()
        }

        private var mapToPreview: CGAffineTransform {
            let display = content.bounds
            let factor = max(display.width / source.width, display.height / source.height)
            return CGAffineTransform(translationX: display.midX, y: display.midY)
                .scaledBy(x: factor, y: factor)
                .translatedBy(x: -source.width / 2, y: -source.height / 2)
        }

        private func fitMap() {
            guard !content.bounds.isEmpty, source.width > 0, source.height > 0 else { return }
            if let motion {
                mapLayers.pan(motion, toDisplay: mapToPreview)
                return
            }
            let factor = mapToPreview.a
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mapLayers.layer.position = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
            mapLayers.setMapScale(factor)
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            guard let palette, !bounds.isEmpty else { return }
            let size = CGSize(width: bounds.width / magnification, height: bounds.height / magnification)
            if traffic == nil || size != content.bounds.size {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                content.bounds = CGRect(origin: .zero, size: size)
                content.position = CGPoint(x: bounds.midX, y: bounds.midY)
                content.setAffineTransform(CGAffineTransform(scaleX: magnification, y: magnification))
                fitMap()
                traffic?.remove()
                traffic = TrafficLayer(parent: content, scale: 2, palette: palette, lightExplore: lightExplore,
                                       labelMode: .preview, style: style, span: span)
                render()
                CATransaction.commit()
            }
        }

        func markerID(at point: CGPoint) -> String? {
            guard !suspended, let layer else { return nil }
            // SwiftUI measures down from the top. The layer tree uses AppKit's y-up coordinates.
            let location = CGPoint(x: point.x, y: bounds.height - point.y)
            return traffic?.nearestID(to: content.convert(location, from: layer), radius: 9 / magnification)
        }

        func set(_ markers: [Marker], in size: CGSize, fadeChanges: Bool, focusedID: String? = nil,
                 artworkCamera: ArtworkCamera? = nil, at mediaTime: CFTimeInterval = CACurrentMediaTime()) {
            // Apply motion changes to retained rotors before a hidden panel reopens.
            guard window?.isVisible == true || markers.isEmpty || self.fadeChanges != fadeChanges else { return }
            self.fadeChanges = fadeChanges
            self.focusedID = focusedID
            self.artworkCamera = artworkCamera
            artworkTime = style == .christmas ? mediaTime : nil
            latest = markers
            if source != size {
                source = size
                fitMap()
            }
            render()
        }

        private func render() {
            guard source.width > 0, source.height > 0, let traffic else { return }
            let transform = mapToPreview
            let points = latest.map { $0.transformed(by: transform) }
            var camera = artworkCamera
            camera?.transform = transform
            traffic.update(points, labels: false, fadeChanges: fadeChanges,
                           at: motion?.time ?? artworkTime ?? CACurrentMediaTime(), focusedID: focusedID,
                           artworkCamera: camera)
        }
    }
}
