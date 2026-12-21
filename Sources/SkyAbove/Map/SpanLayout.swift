import Foundation

/// Reconstruct the monitor arrangement in millimeters, then express it in
/// canvas units where the anchor's long edge retains its desktop length.
struct SpanLayout {
    let displays: [DisplayInfo]
    let anchor: CGRect
    /// Shared MapKit points per canvas unit. Each display requests its
    /// own backing scale when extracting the image from the snapshot.
    let snapshotScale: CGFloat
    private let frames: [String: CGRect]

    func frame(for display: DisplayInfo) -> CGRect {
        frames[display.id] ?? display.frame
    }

    /// Convert an AppKit pointer position to the same absolute canvas space
    /// as the map. A gap in the logical desktop has no corresponding panel.
    func mapPoint(at screenPoint: CGPoint) -> CGPoint? {
        guard let display = displays.first(where: { $0.frame.contains(screenPoint) }) else { return nil }
        let source = display.frame
        let target = frame(for: display)
        if source == target { return screenPoint }
        return CGPoint(x: target.minX + (screenPoint.x - source.minX) * target.width / source.width,
                       y: target.minY + (screenPoint.y - source.minY) * target.height / source.height)
    }

    private struct Screen {
        let display: DisplayInfo
        var millimeters: CGRect
    }

    init(displays: [DisplayInfo], anchor: CGRect, sizes: [String: CGSize]) {
        self.displays = displays
        // Keep both the fallback density and any ambiguous junctions stable
        // when the user switches anchors or macOS reorders its screen list.
        let ordered = displays.filter {
            let frame = $0.frame
            return frame.minX.isFinite && frame.maxX.isFinite && frame.minX < frame.maxX &&
                frame.minY.isFinite && frame.maxY.isFinite && frame.minY < frame.maxY
        }.sorted { $0.id < $1.id }
        let known = sizes.filter { _, size in
            size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
        }
        guard let reference = ordered.first(where: { known[$0.id] != nil }),
              let size = known[reference.id] else {
            self.anchor = anchor
            snapshotScale = 1
            frames = [:]
            return
        }
        let mmPerPoint = CGSize(width: size.width / reference.frame.width, height: size.height / reference.frame.height)
        var pending = ordered.map { display in
            let size = known[display.id] ?? CGSize(width: display.frame.width * mmPerPoint.width,
                                                   height: display.frame.height * mmPerPoint.height)
            return Screen(display: display, millimeters: CGRect(origin: .zero, size: size))
        }

        // Attach the longest shared edge first. A disconnected group starts
        // at the nearest gap only after all actual neighbors are placed.
        var placed = [pending.removeFirst()]
        while !pending.isEmpty {
            var best = (score: -CGFloat.infinity, parent: placed[0], index: 0)
            for parent in placed {
                for (index, child) in pending.enumerated() {
                    let score = Self.contact(parent.display.frame, child.display.frame)
                    if score > best.score { best = (score, parent, index) }
                }
            }
            var child = pending.remove(at: best.index)
            let a = best.parent.display.frame, b = child.display.frame
            let parent = best.parent.millimeters
            let x = Self.offset(from: a.minX...a.maxX, length: parent.width, to: b.minX...b.maxX,
                                length: child.millimeters.width, gapScale: mmPerPoint.width)
            let y = Self.offset(from: a.minY...a.maxY, length: parent.height, to: b.minY...b.maxY,
                                length: child.millimeters.height, gapScale: mmPerPoint.height)
            child.millimeters.origin = CGPoint(x: parent.minX + x, y: parent.minY + y)
            placed.append(child)
        }

        guard let focus = placed.first(where: { $0.display.frame == anchor })?.millimeters else {
            self.anchor = anchor
            snapshotScale = 1
            frames = [:]
            return
        }
        let scale = max(anchor.width, anchor.height) / max(focus.width, focus.height)
        func canvas(_ rect: CGRect) -> CGRect {
            CGRect(x: anchor.midX + (rect.minX - focus.midX) * scale,
                   y: anchor.midY + (rect.minY - focus.midY) * scale,
                   width: rect.width * scale, height: rect.height * scale)
        }
        self.anchor = canvas(focus)
        frames = placed.reduce(into: [:]) { $0[$1.display.id] = canvas($1.millimeters) }
        // Preserve Explore's zoom across seams and supply at least one source
        // pixel per backing pixel on both axes, even after manual calibration.
        snapshotScale = placed.reduce(CGFloat(1)) { density, screen in
            max(density, Self.nativeScale(screen.display, in: canvas(screen.millimeters)))
        }
    }

    private static func nativeScale(_ display: DisplayInfo, in footprint: CGRect) -> CGFloat {
        // MapKit truncates fractional point sizes. Round up one ULP if
        // the divide/multiply round trip would lose the last column or row.
        func required(_ points: CGFloat, across length: CGFloat) -> CGFloat {
            let target = points.rounded(.up)
            let ratio = target / length
            return ratio * length < target ? ratio.nextUp : ratio
        }
        return max(required(display.frame.width, across: footprint.width),
                   required(display.frame.height, across: footprint.height))
    }

    func requestScale(for display: DisplayInfo) -> CGFloat {
        // Extreme size corrections can otherwise request gigapixel bitmaps.
        // Limit only this panel's excess samples, never its native density
        // or the physical map rectangle.
        let area = frame(for: display)
        let limit = 8192 / (max(area.width, area.height) * display.scale)
        return min(snapshotScale, max(limit, Self.nativeScale(display, in: area)))
    }

    private static func contact(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let x = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let y = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        if x < 0 || y < 0 { return -hypot(min(0, x), min(0, y)) }
        return max(x, y)
    }

    /// Return the child's origin relative to its parent along one axis.
    private static func offset(from parent: ClosedRange<CGFloat>, length parentLength: CGFloat,
                               to child: ClosedRange<CGFloat>, length childLength: CGFloat,
                               gapScale: CGFloat) -> CGFloat {
        let low = parent.lowerBound, high = parent.upperBound
        let start = child.lowerBound, end = child.upperBound
        if start >= high { return parentLength + (start - high) * gapScale }
        if end <= low { return -childLength - (low - end) * gapScale }
        // Preserve a uniquely aligned edge. Otherwise match the midpoint
        // of the logical overlap at the same physical point on each panel.
        if start == low && end != high { return 0 }
        if end == high && start != low { return parentLength - childLength }
        let join = (max(start, low) + min(end, high)) / 2
        return (join - low) / (high - low) * parentLength - (join - start) / (end - start) * childLength
    }
}
