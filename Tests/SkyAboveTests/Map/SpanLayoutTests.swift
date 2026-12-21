import Foundation
import MapKit
import Testing
@testable import SkyAbove

struct SpanLayoutTests {
    private let main = DisplayInfo(id: "a", name: "Main", frame: CGRect(x: 0, y: 0, width: 1000, height: 700), scale: 2)
    private let mainSize = CGSize(width: 500, height: 300)
    private let wideSize = CGSize(width: 600, height: 340)
    private let portraitSize = CGSize(width: 240, height: 620)

    @Test(arguments: [false, true], [-380.0, -190.0, 0.0])
    func horizontalNeighborsKeepTheirAlignedEdgeOrMidline(left: Bool, y: Double) {
        let frame = CGRect(x: left ? -1920 : 1000, y: y, width: 1920, height: 1080)
        let other = DisplayInfo(id: "b", name: "Wide", frame: frame, scale: 1)
        let layout = SpanLayout(displays: [main, other], anchor: main.frame, sizes: [main.id: mainSize, other.id: wideSize])
        #expect(layout.anchor == CGRect(x: 0, y: 50, width: 1000, height: 600))
        #expect(layout.frame(for: main) == layout.anchor)
        let mapped = layout.frame(for: other)
        #expect(mapped.size == CGSize(width: 1200, height: 680))
        #expect(left ? mapped.maxX == layout.anchor.minX : mapped.minX == layout.anchor.maxX)
        if y == 0 { #expect(mapped.minY == layout.anchor.minY) }
        else if y == -380 { #expect(mapped.maxY == layout.anchor.maxY) }
        else { #expect(mapped.midY == layout.anchor.midY) }
    }

    @Test(arguments: [false, true], [0.0, 300.0, 600.0])
    func verticalNeighborsRespectTheCurrentPortraitOrientation(above: Bool, x: Double) {
        let frame = CGRect(x: x, y: above ? 700 : -1000, width: 400, height: 1000)
        let portrait = DisplayInfo(id: "b", name: "Vertical", frame: frame, scale: 1)
        let layout = SpanLayout(displays: [portrait, main], anchor: main.frame,
                                sizes: [main.id: mainSize, portrait.id: portraitSize])
        let mapped = layout.frame(for: portrait)
        #expect(mapped.size == CGSize(width: 480, height: 1240))
        #expect(above ? mapped.minY == layout.anchor.maxY : mapped.maxY == layout.anchor.minY)
        if x == 0 { #expect(mapped.minX == layout.anchor.minX) }
        else if x == 600 { #expect(mapped.maxX == layout.anchor.maxX) }
        else { #expect(mapped.midX == layout.anchor.midX) }
    }

    @Test func staggeredChainJoinsAtTheSharedMidpointAndKeepsItsShapeWhenReanchored() {
        let middle = DisplayInfo(id: "c", name: "Vertical", frame: CGRect(x: 1000, y: 200, width: 400, height: 1000), scale: 1)
        let end = DisplayInfo(id: "b", name: "Wide", frame: CGRect(x: 1400, y: 200, width: 1280, height: 720), scale: 2)
        let sizes = [main.id: mainSize, middle.id: portraitSize, end.id: wideSize]
        let layout = SpanLayout(displays: [end, main, middle], anchor: main.frame, sizes: sizes)
        let panel = layout.frame(for: middle)
        let last = layout.frame(for: end)
        #expect(panel.minX == layout.anchor.maxX)
        #expect(last.minX == panel.maxX)
        #expect(last.minY == panel.minY)
        // The common logical y interval is 200...700. Join both panels at 450.
        let seam = layout.anchor.minY + 450 / main.frame.height * layout.anchor.height
        #expect(abs(panel.minY + 250 / middle.frame.height * panel.height - seam) < 1e-8)

        let reordered = SpanLayout(displays: [main, middle, end], anchor: main.frame, sizes: sizes)
        let moved = SpanLayout(displays: [middle, end, main], anchor: middle.frame, sizes: sizes)
        #expect(abs(moved.anchor.height - middle.frame.height) < 1e-8)
        #expect(abs(moved.anchor.midX - middle.frame.midX) < 1e-8)
        #expect(abs(moved.anchor.midY - middle.frame.midY) < 1e-8)
        let factor = moved.anchor.height / panel.height
        for screen in layout.displays {
            let before = layout.frame(for: screen)
            let after = moved.frame(for: screen)
            #expect(reordered.frame(for: screen) == before)
            #expect(abs(after.width - before.width * factor) < 1e-8)
            #expect(abs(after.height - before.height * factor) < 1e-8)
            #expect(abs((after.midX - moved.anchor.midX) - (before.midX - panel.midX) * factor) < 1e-8)
            #expect(abs((after.midY - moved.anchor.midY) - (before.midY - panel.midY) * factor) < 1e-8)
        }
    }

    @Test func aDisconnectedScreenRetainsTheGapAndUsesKnownDensityForMissingMeasurements() {
        let other = DisplayInfo(id: "b", name: "Wide", frame: CGRect(x: 1100, y: 0, width: 1920, height: 1080), scale: 1)
        let layout = SpanLayout(displays: [main, other], anchor: main.frame, sizes: [main.id: mainSize])
        let mapped = layout.frame(for: other)
        #expect(mapped.minX - layout.anchor.maxX == 100)
        #expect(mapped.minY == layout.anchor.minY)
        #expect(mapped.width == other.frame.width)
        #expect(abs(mapped.height - 1080 * 600.0 / 700) < 1e-8)
        let unknownAnchor = SpanLayout(displays: [main, other], anchor: main.frame, sizes: [other.id: wideSize])
        #expect(unknownAnchor.anchor.width == main.frame.width)
        #expect(unknownAnchor.frame(for: other).width == other.frame.width)
    }

    @Test func identicalLogicalHeightsKeepDifferentPhysicalHeightsCentered() {
        let other = DisplayInfo(id: "b", name: "Wide", frame: main.frame.offsetBy(dx: 1000, dy: 0), scale: 1)
        let layout = SpanLayout(displays: [main, other], anchor: main.frame, sizes: [main.id: mainSize, other.id: wideSize])
        let mapped = layout.frame(for: other)
        #expect(mapped.midY == layout.anchor.midY)
        #expect(mapped.height > layout.anchor.height)
        #expect(mapped.minX == layout.anchor.maxX)
    }

    @Test func missingOrInvalidMeasurementsKeepLogicalCoordinates() {
        let other = DisplayInfo(id: "b", name: "Display", frame: CGRect(x: -900, y: 80, width: 900, height: 600), scale: 1)
        let screens = [other, main]
        let invalid = [main.id: CGSize.zero, other.id: CGSize(width: CGFloat.nan, height: 340)]
        for sizes in [invalid, [:]] {
            let layout = SpanLayout(displays: screens, anchor: main.frame, sizes: sizes)
            #expect(layout.displays == screens)
            #expect(layout.anchor == main.frame)
            #expect(layout.frame(for: other) == other.frame)
            #expect(layout.mapPoint(at: CGPoint(x: -450, y: 380)) == CGPoint(x: -450, y: 380))
        }
    }

    @Test func pointerCoordinatesUseTheActualDisplayAndPreserveTheAbsoluteOrigin() {
        let left = DisplayInfo(id: "l", name: "Left", frame: main.frame.offsetBy(dx: -1000, dy: -300), scale: 2)
        let right = DisplayInfo(id: "r", name: "Right", frame: CGRect(x: 0, y: -300, width: 1920, height: 1080), scale: 1)
        let layout = SpanLayout(displays: [right, left], anchor: left.frame, sizes: [left.id: mainSize, right.id: wideSize])
        #expect(layout.mapPoint(at: CGPoint(x: -500, y: 50)) == CGPoint(x: -500, y: 50))
        #expect(layout.mapPoint(at: CGPoint(x: 0, y: -300)) == CGPoint(x: 0, y: -250))
        #expect(layout.mapPoint(at: CGPoint(x: 960, y: 240)) == CGPoint(x: 600, y: 90))
        #expect(layout.mapPoint(at: CGPoint(x: -500, y: 600)) == nil)
    }

    @Test(arguments: [false, true], [1.0, 2.0])
    func lgAndMacBookKeepFullResolutionWithEitherAnchor(anchorOnLG: Bool, externalScale: Double) throws {
        let lg = DisplayInfo(id: "lg", name: "LG HDR 4K",
                             frame: CGRect(x: 0, y: 0, width: 3840 / externalScale, height: 2160 / externalScale),
                             scale: externalScale)
        let mac = DisplayInfo(id: "mac", name: "MacBook Pro",
                              frame: CGRect(x: 126, y: -982, width: 1512, height: 982), scale: 2)
        let sizes = [lg.id: CGSize(width: 598.38, height: 340.77), mac.id: CGSize(width: 301.21, height: 195.63)]
        let layout = SpanLayout(displays: [lg, mac], anchor: anchorOnLG ? lg.frame : mac.frame, sizes: sizes)
        try expectFullResolutionAndSharedZoom(layout)
    }

    @Test(arguments: [0, 1, 2], [false, true])
    func calibratedPortraitCanRequireHigherDensityOnEitherAxis(anchorIndex: Int, calibrated: Bool) throws {
        let wide = DisplayInfo(id: "wide", name: "Wide",
                               frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440), scale: 1)
        let portrait = DisplayInfo(id: "portrait", name: "Portrait",
                                   frame: CGRect(x: 1000, y: -180, width: 1440, height: 2560), scale: 2)
        let screens = [wide, main, portrait]
        // The portrait's short axis needs the highest density before
        // calibration. Its long axis becomes the limiting one afterward.
        let measured = calibrated ? CGSize(width: 255, height: 396) : CGSize(width: 230, height: 430)
        let layout = SpanLayout(displays: screens, anchor: screens[anchorIndex].frame,
                                sizes: [wide.id: wideSize, main.id: mainSize, portrait.id: measured])
        try expectFullResolutionAndSharedZoom(layout)
    }

    @Test func extremeCalibrationOnlyLimitsTheOversampledPanel() throws {
        let dense = DisplayInfo(id: "small", name: "Compact",
                                frame: CGRect(x: 1000, y: 0, width: 1600, height: 900), scale: 2)
        let displays = [main, dense]
        let layout = SpanLayout(displays: displays, anchor: main.frame,
                                sizes: [main.id: mainSize, dense.id: CGSize(width: 80, height: 45)])
        #expect(layout.requestScale(for: dense) == layout.snapshotScale)
        #expect(layout.requestScale(for: main) < layout.snapshotScale)
        for panel in displays {
            let footprint = layout.frame(for: panel)
            let map = try #require(Projection(spanning: .seattle, anchor: layout.anchor, viewport: footprint,
                                              span: 640, snapshotScale: layout.requestScale(for: panel)))
            let original = try #require(Projection(spanning: .seattle, anchor: layout.anchor, viewport: footprint,
                                                   span: 640, snapshotScale: layout.snapshotScale))
            #expect(map.mercatorRect.minX == original.mercatorRect.minX)
            #expect(map.mercatorRect.minY == original.mercatorRect.minY)
            #expect(map.mercatorRect.width == original.mercatorRect.width)
            #expect(map.mercatorRect.height == original.mercatorRect.height)
            #expect(map.snapshotSize.width >= panel.frame.width)
            #expect(map.snapshotSize.height >= panel.frame.height)
            #expect(map.snapshotSize.width * panel.scale <= 8192)
        }
    }

    private func expectFullResolutionAndSharedZoom(_ layout: SpanLayout) throws {
        var commonZoom: Double?
        for display in layout.displays {
            let map = try #require(Projection(spanning: .seattle, anchor: layout.anchor, viewport: layout.frame(for: display),
                                              span: 640, snapshotScale: layout.requestScale(for: display)))
            let request = map.snapshotSize
            let rect = map.mercatorRect
            let zoom = commonZoom ?? Double(request.width) / rect.width
            commonZoom = zoom
            for (points, required, extent) in [(request.width, display.frame.width, rect.width),
                                                (request.height, display.frame.height, rect.height)] {
                #expect(points.isFinite)
                #expect(points + 1e-7 >= required, "Snapshot undersamples \(display.name)")
                // MapKit rounds the request to whole points before the
                // display's backing scale determines the target pixel count.
                let pixels = points.rounded(.down) * display.scale
                #expect(pixels >= required * display.scale, "Insufficient backing pixels for \(display.name)")
                #expect(abs(Double(points.rounded()) - zoom * extent) <= 1, "Different MapKit zoom on \(display.name)")
            }
        }
    }
}
