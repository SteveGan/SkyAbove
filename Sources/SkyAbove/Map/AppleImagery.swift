import AppKit
import MapKit

/// Capture the appearance with the request. A new system appearance can
/// arrive while MapKit is still drawing the previous image.
struct MapAppearance: Equatable, Sendable {
    let base: BasemapStyle
    let lightExplore: Bool

    init(_ base: BasemapStyle, dark: Bool = false) {
        self.base = base
        lightExplore = base == .explore && !dark
    }

    @MainActor
    func options(for map: Projection) -> MKMapSnapshotter.Options? {
        let options = MKMapSnapshotter.Options()
        options.size = map.snapshotSize
        options.mapRect = map.mercatorRect
        switch base {
        case .christmas:
            return nil
        case .satellite:
            options.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        case .explore:
            let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
            configuration.pointOfInterestFilter = .excludingAll
            options.preferredConfiguration = configuration
            options.appearance = NSAppearance(named: lightExplore ? .aqua : .darkAqua)
        }
        return options
    }
}

/// Keep the last successful map or local texture. The preview shares the
/// same CGImage, including across location changes for local artwork.
@MainActor
final class AppleImagery {
    typealias Load = @MainActor (Projection, MapAppearance, Double) async throws -> CGImage

    struct Viewport: Equatable {
        let mercatorRect: MKMapRect
        let size: CGSize
        let snapshotSize: CGSize
        let displaySize: CGSize
        let scale: Double
        let style: MapAppearance

        init(_ map: Projection, scale: Double, style: MapAppearance, displaySize: CGSize? = nil) {
            mercatorRect = map.mercatorRect
            size = map.size
            snapshotSize = map.snapshotSize
            self.displaySize = displaySize ?? map.size
            self.scale = scale
            self.style = style
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.style == rhs.style && lhs.coversSameArea(as: rhs)
        }

        func coversSameArea(as other: Viewport) -> Bool {
            // A neighboring screen's own latitude doesn't determine its zoom.
            mercatorRect.minX == other.mercatorRect.minX && mercatorRect.minY == other.mercatorRect.minY &&
                mercatorRect.width == other.mercatorRect.width && mercatorRect.height == other.mercatorRect.height &&
                size == other.size && snapshotSize == other.snapshotSize &&
                displaySize == other.displaySize && scale == other.scale
        }
    }

    private let load: Load
    private var current: (viewport: Viewport, image: CGImage)?

    init(load: @escaping Load = AppleImagery.snapshot) {
        self.load = load
    }

    func clear() { current = nil }

    func restore(_ image: CGImage, for viewport: Viewport) {
        current = (viewport, image)
    }

    func image(for map: Projection, style: MapAppearance, scale: Double, allowNetwork: Bool) async throws -> CGImage? {
        try await image(for: map, viewport: Viewport(map, scale: scale, style: style), allowNetwork: allowNetwork)
    }

    func image(for map: Projection, viewport: Viewport, allowNetwork: Bool) async throws -> CGImage? {
        try Task.checkCancellation()
        if let current, current.viewport == viewport { return current.image }
        let result: CGImage
        if viewport.style.base.isAbstract {
            // Only traffic uses the projection. Reuse the screen-sized texture
            // across location and range changes, including while offline.
            if let current, current.viewport.style == viewport.style,
               current.viewport.displaySize == viewport.displaySize, current.viewport.scale == viewport.scale {
                return current.image
            }
            guard let texture = try await Self.background(for: viewport) else { return nil }
            result = texture
        } else {
            // Keep the displayed map cached even if a new style can't load.
            guard allowNetwork else { return nil }
            let image = try? await load(map, viewport.style, viewport.scale)
            try Task.checkCancellation()
            guard let source = image else { return nil }
            result = try await Self.fit(source, to: viewport)
        }
        try Task.checkCancellation()
        current = (viewport, result)
        return result
    }

    @concurrent
    private static func background(for viewport: Viewport) async throws -> CGImage? {
        try Task.checkCancellation()
        return ChristmasArtwork.background(size: viewport.displaySize, scale: viewport.scale)
    }

    // Span can oversample a less dense panel substantially. Filter once
    // before caching so the wallpaper and preview only retain native pixels.
    @concurrent
    private static func fit(_ image: CGImage, to viewport: Viewport) async throws -> CGImage {
        try Task.checkCancellation()
        let width = Int(ceil(viewport.displaySize.width * viewport.scale))
        let height = Int(ceil(viewport.displaySize.height * viewport.scale))
        guard width > 0, height > 0, image.width >= width, image.height >= height,
              image.width > width || image.height > height,
              let space = image.colorSpace, space.model == .rgb,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    private static func snapshot(for map: Projection, style: MapAppearance, scale: Double) async throws -> CGImage {
        // Coalesce rapid zoom changes or the first location fix on launch.
        try await Task.sleep(for: .milliseconds(150))
        guard let options = style.options(for: map) else { throw CocoaError(.featureUnsupported) }
        let snapshotter = MKMapSnapshotter(options: options)

        // MapKit can suppress the completion callback after cancellation.
        // Finishing the stream also ends the wait if the service stalls.
        let (images, output) = AsyncStream<CGImage>.makeStream()
        let timeout = Task {
            try await Task.sleep(for: .seconds(8))
            output.finish()
        }
        defer {
            timeout.cancel()
            output.finish()
            snapshotter.cancel()
        }
        start(snapshotter, for: map, scale: scale, output: output)
        for await image in images { return image }
        try Task.checkCancellation()
        throw URLError(.cannotLoadFromNetwork)
    }

    private static func start(_ snapshotter: MKMapSnapshotter, for map: Projection, scale: Double,
                              output: AsyncStream<CGImage>.Continuation) {
        snapshotter.start { snapshot, _ in
            defer { output.finish() }
            guard let snapshot, matches(snapshot, map: map) else { return }
            let transform = NSAffineTransform()
            transform.scale(by: scale)
            guard let image = snapshot.image.cgImage(forProposedRect: nil, context: nil,
                                                     hints: [.ctm: transform]),
                  image.width > 0, image.height > 0 else { return }
            output.yield(image)
        }
    }

    // Don't draw overlays over a different extent if MapKit clamps the camera.
    private static func matches(_ snapshot: MKMapSnapshotter.Snapshot, map: Projection) -> Bool {
        // MapKit rounds fractional request dimensions to whole points.
        // The complete returned image will fill the exact physical viewport.
        let actualSize = snapshot.image.size
        guard abs(actualSize.width - map.snapshotSize.width) < 1.01,
              abs(actualSize.height - map.snapshotSize.height) < 1.01 else { return false }
        for fraction in [0.1, 0.5, 0.9] {
            let expected = CGPoint(x: actualSize.width * fraction, y: actualSize.height * fraction)
            let point = map.coordinate(at: CGPoint(x: map.size.width * fraction, y: map.size.height * fraction))
            let actual = snapshot.point(for: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
            guard hypot(actual.x - expected.x, actual.y - expected.y) < 1 else { return false }
        }
        return true
    }
}
