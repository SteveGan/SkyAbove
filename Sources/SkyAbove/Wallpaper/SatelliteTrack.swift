import QuartzCore

/// A single passage through this map. The two samples at the moving icon
/// are its actual animation endpoints, including any correction from a new fix.
struct SatelliteTrack {
    typealias Builder = @Sendable (TrafficLabels.Motion) -> SatelliteTrack

    /// Runs from the predicted exit back to the entry. Both fractions
    /// measure the icon's distance along this path from the exit.
    let path: CGPath
    let startFraction: CGFloat
    let endFraction: CGFloat
    let duration: TimeInterval
    let cameraOffset: CGPoint

    private static func fractionInside(_ bounds: CGRect, from start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x, dy = end.y - start.y
        var t = 1.0
        if dx > 0 { t = min(t, (bounds.maxX - start.x) / dx) }
        if dx < 0 { t = min(t, (bounds.minX - start.x) / dx) }
        if dy > 0 { t = min(t, (bounds.maxY - start.y) / dy) }
        if dy < 0 { t = min(t, (bounds.minY - start.y) / dy) }
        return t
    }

    init(satellite: Satellite, map: Projection, endDate: Date, motion: TrafficLabels.Motion,
         usesCameraMotion: Bool = false) {
        // Draw the whole pass in one projection. Pan it by the difference
        // between orbital motion over the ground and motion on the display.
        let end: CGPoint
        if usesCameraMotion, motion.duration > 0 {
            end = satellite.position(at: endDate).map(map.project) ?? motion.start
        } else {
            end = motion.end
        }
        cameraOffset = CGPoint(x: motion.end.x - end.x, y: motion.end.y - end.y)
        let bounds = map.bounds.union(map.bounds.offsetBy(dx: -cameraOffset.x, dy: -cameraOffset.y))
        func sample(from point: CGPoint, at date: Date, step: Double) -> (points: [CGPoint], length: CGFloat) {
            var points = [point]
            var length = 0.0
            var previous = point
            // Reuse the same orbital samples even when the timer fires a
            // fraction of a second late. This also fixes the point at expiry.
            let anchor = date.timeIntervalSince(satellite.epoch).rounded(step > 0 ? .down : .up)
            // Stop at the first edge or expired sample. Bound the work even
            // for a model that never leaves the viewport.
            for second in 1...3600 {
                let instant = satellite.epoch.addingTimeInterval(anchor + step * Double(second))
                guard let location = satellite.position(at: instant) else { break }
                let next = map.project(location)
                guard next.x.isFinite, next.y.isFinite else { break }
                let dx = next.x - previous.x, dy = next.y - previous.y
                let t = Self.fractionInside(bounds, from: previous, to: next)
                length += hypot(dx, dy) * t
                points.append(CGPoint(x: previous.x + dx * t, y: previous.y + dy * t))
                if t < 1 { break }
                previous = next
            }
            return (points, length)
        }

        let moving = motion.start != end || cameraOffset != .zero
        let startDate = moving ? endDate.addingTimeInterval(-motion.duration) : endDate
        let past = sample(from: motion.start, at: startDate, step: -1)
        let future = sample(from: end, at: endDate, step: 1)
        let travel = hypot(end.x - motion.start.x, end.y - motion.start.y)
        let total = past.length + travel + future.length
        let line = CGMutablePath()
        // Core Animation starts the dash pattern at strokeStart. Keep that
        // end fixed at the exit and trim only the tail of the dashed stroke.
        line.addLines(between: future.points.reversed() + past.points)
        path = line
        startFraction = total > 0 ? (future.length + travel) / total : 0
        endFraction = total > 0 ? future.length / total : 0
        duration = moving ? motion.duration : 0
    }
}

/// Keep the ground track fixed to the map while its solid/dashed split follows the icon.
@MainActor
final class SatelliteTrackLayer {
    let group = CALayer()
    private var strokes = [(past: CAShapeLayer, future: CAShapeLayer)]()
    var path: CGPath? { strokes.last?.past.path }
    private var cachedHitArea: CGPath?
    private var pan: (start: CFTimeInterval, duration: CFTimeInterval, offset: CGPoint)?
    var hitArea: CGPath? {
        if let cachedHitArea { return cachedHitArea }
        cachedHitArea = path?.copy(strokingWithWidth: 12, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return cachedHitArea
    }

    func hitArea(at time: CFTimeInterval) -> CGPath? {
        guard let pan else { return hitArea }
        let fraction = min(1, max(0, (time - pan.start) / pan.duration))
        var transform = CGAffineTransform(translationX: pan.offset.x * fraction, y: pan.offset.y * fraction)
        return hitArea?.copy(using: &transform)
    }

    init(parent: CALayer, scale: CGFloat, color: Int, lightExplore: Bool = false) {
        group.name = "SkyAbove.satelliteTrack"
        group.frame = parent.bounds
        group.zPosition = -1
        parent.insertSublayer(group, at: 0)
        let width: CGFloat = 1.5
        // Keep both edges behind the main strokes, including at their moving join.
        if lightExplore {
            addStrokes(color: LightExploreInk.edge.ink(0.9 * LightExploreInk.weight),
                       width: width + 1.05 * LightExploreInk.weight, scale: scale)
        }
        addStrokes(color: color.ink(0.9), width: width, scale: scale)
    }

    private func addStrokes(color: CGColor, width: CGFloat, scale: CGFloat) {
        let past = CAShapeLayer()
        let future = CAShapeLayer()
        for stroke in [past, future] {
            stroke.frame = group.bounds
            stroke.contentsScale = scale
            stroke.fillColor = nil
            stroke.strokeColor = color
            stroke.lineWidth = width
            stroke.lineCap = .round
            stroke.lineJoin = .round
            group.addSublayer(stroke)
        }
        future.lineDashPattern = [6, 5]
        strokes.append((past, future))
    }

    func update(_ track: SatelliteTrack, at time: CFTimeInterval) {
        cachedHitArea = nil
        let offset = track.cameraOffset
        if offset != .zero, track.duration > 0 {
            pan = (time, track.duration, offset)
            group.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y))
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
            move.toValue = NSValue(caTransform3D: group.transform)
            move.duration = track.duration
            move.beginTime = time
            move.fillMode = .backwards
            move.timingFunction = CAMediaTimingFunction(name: .linear)
            group.add(move, forKey: "transform")
        } else if pan != nil {
            pan = nil
            group.removeAnimation(forKey: "transform")
            group.setAffineTransform(.identity)
        }
        for (past, future) in strokes {
            past.path = track.path
            future.path = track.path
        }
        moveSplit(from: track.startFraction, to: track.endFraction, duration: track.duration, at: time)
    }

    private func moveSplit(from start: CGFloat, to end: CGFloat, duration: TimeInterval, at time: CFTimeInterval) {
        for (past, future) in strokes {
            past.strokeStart = end
            future.strokeEnd = end
            for (stroke, key) in [(past, "strokeStart"), (future, "strokeEnd")] {
                guard duration > 0 else {
                    stroke.removeAnimation(forKey: key)
                    continue
                }
                let animation = CABasicAnimation(keyPath: key)
                animation.fromValue = start
                animation.toValue = end
                animation.beginTime = time
                animation.duration = duration
                animation.timingFunction = CAMediaTimingFunction(name: .linear)
                stroke.add(animation, forKey: key)
            }
        }
    }
}
