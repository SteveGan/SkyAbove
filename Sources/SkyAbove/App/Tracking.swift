import Foundation

/// Keeps expensive catalog scans on the cooperative pool. At orbital speeds
/// a 150 km margin comfortably covers one ten-second update interval.
enum Tracking {
    static let animationInterval = 1.0
    // Resume short stalls from the last endpoint. After a long absence
    // (e.g. sleep), obsolete screen positions should not be replayed.
    static let followContinuityWindow = 8.0
    // Overlap successive moves so a late timer doesn't stop the aircraft.
    static let flightLookAhead = animationInterval + 0.25
    static let positionResetDistance: CGFloat = 180

    /// Correct about a third of the remaining report error per second.
    /// All three positions must be in the same projection so camera travel
    /// cannot be mistaken for aircraft speed or reverse the correction.
    static func correctedFlight(from displayed: CGPoint, current: CGPoint, predicted: CGPoint,
                                duration: TimeInterval) -> CGPoint {
        guard displayed != current else { return predicted }
        let dx = predicted.x - current.x
        let dy = predicted.y - current.y
        let fraction = min(1, duration / 3)
        let correctionX = (current.x - displayed.x) * fraction
        let correctionY = (current.y - displayed.y) * fraction
        let distanceSquared = dx * dx + dy * dy
        let along = dx * correctionX + dy * correctionY
        // Keep at least half the forward speed without limiting lateral corrections.
        let travel = distanceSquared > 0 ? max(1, 0.5 - along / distanceSquared) : 1
        return CGPoint(x: displayed.x + travel * dx + correctionX,
                       y: displayed.y + travel * dy + correctionY)
    }

    @concurrent
    static func nearby(_ catalog: [Satellite], center: GeoPoint, radius: Double) async -> [Satellite] {
        Satellite.nearby(in: catalog, center: center, radiusKM: radius + 150, at: .now)
    }

    @concurrent
    static func nearby(_ catalog: [Satellite], regions: [TrackingRegion], including ids: Set<String> = [],
                       displayDelays: Set<TimeInterval> = [], at date: Date = .now) async -> [Satellite] {
        let areas = TrackingRegion.coalesced(regions, roundingCenters: false)
        var seen = Set<String>()
        var visible = [Satellite]()
        // A long gesture can move a satellite beyond the shortlist margin.
        // Keep the displayed pass as well as the live one while catching up.
        let dates = [date] + displayDelays.map { date.addingTimeInterval(-$0) }
        for time in dates {
            for area in areas {
                guard !Task.isCancelled else { return [] }
                let matches = Satellite.nearby(in: catalog, center: area.center, radiusKM: area.radius + 150, at: time)
                if dates.count == 1 && areas.count == 1 && ids.isEmpty { return matches }
                for satellite in matches where seen.insert(satellite.id).inserted {
                    visible.append(satellite)
                }
            }
        }
        // A followed satellite may be far outside the previous map after
        // the screen was covered. Resolve it from the catalog before panning.
        if !ids.isSubset(of: seen) {
            for satellite in catalog where ids.contains(satellite.id) && seen.insert(satellite.id).inserted {
                if satellite.position(at: date) != nil { visible.append(satellite) }
            }
        }
        // Keep the same catalog ordering across overlapping regions.
        return visible.sorted { $0.priority < $1.priority }
    }

    static func delay(_ seconds: Double) async {
        do { try await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(50)) }
        catch { /* The owning loop checks cancellation before starting any more work. */ }
    }
}
