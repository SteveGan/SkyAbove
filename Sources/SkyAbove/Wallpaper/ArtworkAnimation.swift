import QuartzCore

/// A one-shot animation has an invisible final state. For Reduce Motion and
/// PNG exports, evaluate the same keyframes once at the sample time instead.
struct ArtworkAnimation {
    let start: CFTimeInterval
    let duration: CFTimeInterval
    let stillTime: CFTimeInterval?

    @MainActor
    func apply(_ layer: CALayer, _ key: String, values: [Double], times: [Double]) {
        if let stillTime {
            let t = min(1, max(0, (stillTime - start) / duration))
            let i = times.firstIndex { $0 >= t } ?? (times.count - 1)
            let value: Double
            if i == 0 {
                value = values[0]
            } else {
                let fraction = (t - times[i - 1]) / (times[i] - times[i - 1])
                value = values[i - 1] + fraction * (values[i] - values[i - 1])
            }
            layer.setValue(value, forKeyPath: key)
            return
        }
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.duration = duration
        animation.beginTime = start
        animation.fillMode = .backwards
        layer.add(animation, forKey: key)
    }
}
