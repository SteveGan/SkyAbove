import QuartzCore

/// One camera tick in the original artwork's coordinates. Both the settings
/// preview and the desktop can display the same move at their own scales.
struct EvergreenMotion {
    let artworkID: UUID
    let start: CGPoint
    let end: CGPoint
    let time: CFTimeInterval
    private let localTime: CFTimeInterval

    init(artworkID: UUID, camera: ArtworkCamera, previous: Self?,
         time: CFTimeInterval, localTime: CFTimeInterval, animated: Bool) {
        self.artworkID = artworkID
        self.time = time
        self.localTime = localTime
        var offset = CGPoint.zero
        if let previous, previous.artworkID == artworkID, localTime >= previous.localTime {
            // A new report can interrupt the last move. Sample the desktop
            // layer's clock so a Space hold never advances the background.
            let t = min(1, (localTime - previous.localTime) / Tracking.animationInterval)
            offset.x = previous.start.x + (previous.end.x - previous.start.x) * t
            offset.y = previous.start.y + (previous.end.y - previous.start.y) * t
        }
        let origin = camera.next.origin
        let moving = animated && camera.map.center != camera.next.center
        // Projection selects the nearest copy at the antimeridian.
        let destination = moving ? camera.next.project(camera.map.center) : origin
        let size = camera.map.size
        let dx = (destination.x - origin.x).truncatingRemainder(dividingBy: size.width)
        let dy = (destination.y - origin.y).truncatingRemainder(dividingBy: size.height)
        // Wrap the midpoint, never the endpoints independently. The motion
        // stays within the adjacent tiles even when it crosses a tile edge.
        let x = (offset.x + dx / 2).remainder(dividingBy: size.width) - dx / 2
        let y = (offset.y + dy / 2).remainder(dividingBy: size.height) - dy / 2
        start = CGPoint(x: x, y: y)
        end = CGPoint(x: x + dx, y: y + dy)
    }

    @MainActor
    static func tiles(for image: CGImage, in bounds: CGRect) -> CALayer {
        let group = CALayer()
        group.name = "SkyAbove.evergreen"
        for y in -1...1 {
            for x in -1...1 {
                let tile = CALayer()
                tile.frame = bounds.offsetBy(dx: CGFloat(x) * bounds.width, dy: CGFloat(y) * bounds.height)
                tile.contents = image
                tile.isOpaque = true
                tile.allowsEdgeAntialiasing = false
                group.addSublayer(tile)
            }
        }
        return group
    }

    @MainActor
    func apply(to group: CALayer) {
        group.position = end
        guard start != end else {
            group.removeAnimation(forKey: "pan")
            return
        }
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = start
        move.toValue = end
        move.duration = Tracking.animationInterval
        move.beginTime = group.convertTime(time, from: nil)
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        move.fillMode = .backwards
        group.add(move, forKey: "pan")
    }
}
