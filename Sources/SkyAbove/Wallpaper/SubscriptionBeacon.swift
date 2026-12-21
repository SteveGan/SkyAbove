import QuartzCore

/// The subscription disc stays behind the glyph, independent of its heading.
@MainActor
struct SubscriptionBeacon {
    nonisolated static let radius = 15.0
    private let disc = CALayer()
    var color: CGColor? { disc.backgroundColor }

    init(color: CGColor, in container: CALayer, below heading: CALayer) {
        disc.name = "SkyAbove.subscriptionDisc"
        disc.backgroundColor = color
        disc.bounds.size = CGSize(width: 2 * Self.radius, height: 2 * Self.radius)
        disc.cornerRadius = Self.radius
        disc.borderColor = MapPainter.markerRimColor.ink()
        disc.borderWidth = MapPainter.markerRimWidth
        disc.shadowColor = 0x050f19.ink()
        disc.shadowOpacity = 0.37
        disc.shadowRadius = 1
        disc.shadowOffset = CGSize(width: 0, height: -0.75)
        disc.shadowPath = CGPath(ellipseIn: disc.bounds, transform: nil)
        container.insertSublayer(disc, below: heading)
    }

    func remove() {
        disc.removeFromSuperlayer()
    }
}
