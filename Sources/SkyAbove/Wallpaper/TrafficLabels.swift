import Foundation

/// Plan label opacity on the same clock as the icon animations. The extra
/// samples let a fade start before a crossing just beyond the next tick.
struct TrafficLabels {
    struct Motion {
        let start: CGPoint
        let end: CGPoint
        let duration: TimeInterval

        func point(after seconds: TimeInterval) -> CGPoint {
            guard duration > 0 else { return end }
            // Continue the track briefly for look-ahead, except at report expiry.
            let t = duration < Tracking.animationInterval ? min(1, seconds / duration) : seconds / duration
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        }
    }

    private struct Sample {
        let points: [CGPoint]
        var labels: [CGRect] = []
    }

    private static let steps = 20
    private static let fadeSteps = 5
    private let safeArea: CGRect
    private let fixed: [CGRect]
    private var samples: [Sample]

    init(bounds: CGRect, cityLabels: [CGRect], motions: [Motion]) {
        safeArea = bounds.insetBy(dx: 12, dy: 42)
        fixed = cityLabels + [CGPoint(x: bounds.midX, y: bounds.midY).box(21)]
        let animated = motions.contains { $0.duration > 0 }
        let last = animated ? Self.steps + Self.fadeSteps + 1 : 0
        samples = (0...last).map { i in
            let time = Double(i) * Tracking.animationInterval / Double(Self.steps)
            return Sample(points: motions.map { $0.point(after: time) })
        }
    }

    /// A name already on screen keeps its slot while other traffic obscures
    /// it. Return nil if the slot is free for a different name.
    mutating func place(_ index: Int, width: CGFloat, initial: Float?) -> [Float]? {
        var values = [Float]()
        var hasRoom = false
        for i in samples.indices {
            let points = samples[i].points
            let point = points[index]
            let box = CGRect(x: point.x + 18, y: point.y - 10, width: width - 8, height: 20)
            guard safeArea.contains(box), !fixed.contains(where: { $0.intersects(box) }) else {
                values.append(0)
                continue
            }
            hasRoom = true
            // Include the icon itself so both names recede even when the
            // other marker is on the side opposite the text.
            let clearance = box.insetBy(dx: -17, dy: -17).union(point.box(22))
            let clear = !points.indices.contains(where: { $0 != index && clearance.contains(points[$0]) })
                && !samples[i].labels.contains(where: { $0.intersects(box) })
            if clear { samples[i].labels.append(box.insetBy(dx: -24, dy: -17)) }
            values.append(clear ? 1 : 0)
        }
        guard hasRoom, initial != nil || values.contains(1) else { return nil }
        guard values.count > 1 else { return values }

        // Leave one sample clear on each side of contact. Limit the slope in
        // both directions so even a pass between two ticks fades out and back.
        for (i, value) in values.enumerated() where value == 0 {
            if i > 0 { values[i - 1] = 0 }
            if i + 1 < values.count { values[i + 1] = 0 }
        }
        let step = 1 / Float(Self.fadeSteps)
        for i in values.indices.dropLast().reversed() {
            values[i] = min(values[i], values[i + 1] + step)
        }
        if let initial { values[0] = min(values[0], initial) }
        for i in 1...Self.steps {
            values[i] = min(values[i], values[i - 1] + step)
        }
        return Array(values.prefix(Self.steps + 1))
    }
}
