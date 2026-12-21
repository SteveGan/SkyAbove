import CoreGraphics
import Foundation

/// Hit testing follows the same linear moves as Core Animation. Keep a small
/// value snapshot so pointer samples never need to query the render server.
struct TrafficHover {
    struct Target {
        let id: String
        let kind: Marker.Kind
        let label: Flight.HoverLabel
        let motion: TrafficLabels.Motion
        let groundTrack: SatelliteTrack.Builder?
        var subscribed = false

        func position(after delay: TimeInterval) -> CGPoint {
            motion.point(after: min(max(0, delay), motion.duration))
        }
    }

    struct Labels: Equatable {
        var visible: String?
        var fading: String?
    }

    static let fadeDuration: TimeInterval = 0.200
    private static let dwell: TimeInterval = 0.300
    private static let satelliteHold: TimeInterval = 1
    private(set) var targets = [Target]()
    private(set) var labels = Labels()
    private var startTime: TimeInterval = 0
    private var lastPointer: CGPoint?
    private var candidate: (id: String, deadline: TimeInterval)?
    private var hideAt: TimeInterval?
    private(set) var fadeStart: TimeInterval = 0
    private var fadeEnd: TimeInterval { fadeStart + Self.fadeDuration }

    mutating func refresh(_ targets: [Target], at time: TimeInterval, animated: Bool,
                          trackArea: (String) -> CGPath?) {
        startTime = time
        self.targets = targets
        guard !targets.isEmpty else {
            reset()
            return
        }
        if let id = labels.visible, !targets.contains(where: { $0.id == id }) {
            labels.visible = nil
            hideAt = nil
        }
        if let id = labels.fading, !animated || time >= fadeEnd || !targets.contains(where: { $0.id == id }) {
            labels.fading = nil
        }
        // A corrected track can move away from or back under a stationary pointer.
        if let lastPointer, candidate != nil || hideAt != nil {
            let hit = hitTest(lastPointer, at: time, trackArea: trackArea)
            updateCandidate(hit, moved: false, at: time)
        }
        hideIfDue(at: time, animated: animated)
    }

    private mutating func reset() {
        lastPointer = nil
        candidate = nil
        hideAt = nil
        labels = Labels()
    }

    private mutating func leave(at time: TimeInterval) {
        candidate = nil
        guard let id = labels.visible, hideAt == nil else { return }
        let kind = targets.first { $0.id == id }?.kind
        hideAt = kind == .satellite ? time + Self.satelliteHold : time
    }

    private mutating func updateCandidate(_ hit: String?, moved: Bool, at time: TimeInterval) {
        guard candidate?.id != hit else { return }
        leave(at: time)
        guard let hit else { return }
        // Only an already open target can regain hover without pointer movement.
        if hit == labels.visible {
            hideAt = nil
            candidate = (hit, time)
        } else if moved {
            candidate = (hit, hit == labels.fading ? time : time + Self.dwell)
        }
    }

    private mutating func hideIfDue(at time: TimeInterval, animated: Bool) {
        if let hideAt, time >= hideAt {
            show(nil, at: time, animated: animated)
        }
    }

    private mutating func show(_ id: String?, at time: TimeInterval, animated: Bool) {
        hideAt = nil
        guard id != labels.visible else { return }
        labels.fading = animated ? labels.visible : nil
        fadeStart = time
        labels.visible = id
    }

    /// One clock drives dwell, retention and crossfade. An unconfirmed pass
    /// over another icon never extends the first label's retention period.
    mutating func move(to point: CGPoint?, at time: TimeInterval, animated: Bool,
                       trackArea: (String) -> CGPath?, exposed: () -> Bool) -> TimeInterval? {
        guard let point else {
            // Tracking stopped. There won't be another tick.
            reset()
            return nil
        }
        if time >= fadeEnd || !animated { labels.fading = nil }

        // A pointer movement starts a dwell. A stationary pointer can finish
        // one, but an icon passing under it cannot start one on its own.
        let moved = lastPointer != nil && lastPointer != point
        lastPointer = point
        var hit = moved || candidate != nil || hideAt != nil ? hitTest(point, at: time, trackArea: trackArea) : nil
        if let id = hit, !exposed() {
            // A covered icon cannot claim focus or dismiss a different label.
            if id == labels.visible {
                reset()
                lastPointer = point
                return nil
            }
            hit = nil
        }
        updateCandidate(hit, moved: moved, at: time)
        if let candidate, time >= candidate.deadline {
            show(candidate.id, at: time, animated: animated)
        }
        hideIfDue(at: time, animated: animated)

        var next = TimeInterval.infinity
        if let candidate, candidate.deadline > time { next = candidate.deadline }
        if let hideAt { next = min(next, hideAt) }
        if labels.fading != nil { next = min(next, fadeEnd) }
        return next.isFinite && next > time ? next - time : nil
    }

    private func hitTest(_ point: CGPoint, at time: TimeInterval, trackArea: (String) -> CGPath?) -> String? {
        // Keep the open satellite through crossings. A fading track can be
        // recovered until another target has taken its place.
        let current = labels.visible ?? labels.fading
        let area = current.flatMap(trackArea)
        if area?.contains(point) == true { return current }

        // Otherwise prefer the nearest icon, breaking ties by drawing order.
        var hit: String?
        var top: CGFloat = -1
        let radiusSquared = 14.0 * 14.0
        var best = radiusSquared
        for target in targets {
            let p = position(of: target, at: time)
            let dx = point.x - p.x, dy = point.y - p.y
            let distance = dx * dx + dy * dy
            if distance <= radiusSquared, area != nil, target.id == current { return target.id }
            let depth = target.kind.depth(subscribed: target.subscribed)
            if distance < best || (distance == best && depth > top) {
                hit = target.id
                best = distance
                top = depth
            }
        }
        return hit
    }

    func position(of target: Target, at time: TimeInterval) -> CGPoint {
        target.position(after: time - startTime)
    }
}

/// Prefer a clear side of the icon, keeping the entire label inside the map.
/// A busy map can change the placement but must never suppress a requested name.
struct HoverLayout {
    private let canvas: CGRect
    private let displayBounds: [CGRect]
    private let obstacles: [CGRect]

    init(bounds: CGRect, cities: [CGRect], targets: [TrafficHover.Target], displayBounds: [CGRect] = []) {
        canvas = bounds
        self.displayBounds = displayBounds
        // A spanning map includes the anchor's actual dot in its shared obstacles.
        let center = displayBounds.isEmpty ? [CGPoint(x: bounds.midX, y: bounds.midY).box(18)] : []
        obstacles = cities + center + targets.map {
            let radius = $0.subscribed ? SubscriptionBeacon.radius : 12
            return $0.motion.start.box(radius).union($0.motion.end.box(radius))
        }
    }

    func placement(for size: CGSize, at point: CGPoint, movingTo end: CGPoint,
                   avoiding track: CGPath? = nil, captions: some Collection<CGRect> = [CGRect](),
                   preferredOffset: CGPoint? = nil) -> (offset: CGPoint, overlapsContent: Bool) {
        // The canvas can have empty space between offset displays. Keep a
        // moving label on its current screen, or the one it is entering.
        let screen = displayBounds.first { $0.contains(point) } ?? displayBounds.first { $0.contains(end) } ?? canvas
        let bounds = screen.insetBy(dx: 6, dy: 6)
        let w = size.width, h = size.height
        let gap = SubscriptionBeacon.radius + 4
        var origins = [
            CGPoint(x: gap, y: -h / 2), CGPoint(x: -gap - w, y: -h / 2),
            CGPoint(x: -w / 2, y: gap), CGPoint(x: -w / 2, y: -gap - h)
        ]
        if let preferredOffset {
            origins.insert(CGPoint(x: preferredOffset.x, y: preferredOffset.y - h / 2), at: 0)
        }
        let line = track?.copy(strokingWithWidth: 3, lineCap: .round, lineJoin: .round, miterLimit: 1)
        if line != nil {
            // Shallow passes can cut through a long name in all four cardinal positions.
            origins += [CGPoint(x: 16, y: 12), CGPoint(x: 16, y: -12 - h),
                        CGPoint(x: -16 - w, y: 12), CGPoint(x: -16 - w, y: -12 - h)]
        }
        let dx = end.x - point.x, dy = end.y - point.y
        var best = (offset: CGPoint.zero, overlapsContent: false)
        var bestScore = Int.max
        for origin in origins {
            let x = min(max(point.x + origin.x, bounds.minX - min(0, dx)), bounds.maxX - w - max(0, dx))
            let y = min(max(point.y + origin.y, bounds.minY - min(0, dy)), bounds.maxY - h - max(0, dy))
            let box = CGRect(x: x, y: y, width: w, height: h)
            let destination = box.offsetBy(dx: dx, dy: dy)
            let swept = box.union(destination)
            var score = box.intersects(point.box(15)) || destination.intersects(end.box(15)) ? 4 : 0
            if let line, line.intersects(CGPath(rect: swept, transform: nil)) { score += 2 }
            if captions.contains(where: { $0.intersects(swept) }) { score += 3 }
            let overlaps = obstacles.contains { $0.intersects(swept) }
            if overlaps { score += 1 }
            if score < bestScore {
                best = (CGPoint(x: box.minX - point.x, y: box.midY - point.y), overlaps)
                bestScore = score
            }
            if score == 0 { break }
        }
        return best
    }
}
