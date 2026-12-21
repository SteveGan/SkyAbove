import Foundation

/// A moving map can still show aircraft outside the next rounded search circle.
/// Keep their original observations only on Follow maps. Fixed maps and the
/// provider's lookup schedule continue to use the unextended regional results.
struct FollowFlightReports {
    private(set) var current = [Flight]()
    private(set) var following = [Flight]()

    func visible(following target: FollowTarget?) -> [Flight] {
        target == nil ? current : following
    }

    mutating func update(_ reports: [Flight], tracking ids: Set<String>, views: [Projection], at date: Date) {
        let previous = following
        let targets = ids.isEmpty ? [] : previous.filter { ids.contains($0.id) && $0.position(at: date) != nil }
        current = FollowSearch.merging(targets, into: reports)
        following = current
        guard !views.isEmpty, !previous.isEmpty else { return }

        // The service deduplicates by airframe. Index once as a wide view can
        // lose hundreds of reports at the same time. Never renew observedAt.
        let indices = Dictionary(uniqueKeysWithValues: current.indices.map { (current[$0].id, $0) })
        for flight in previous {
            let index = indices[flight.id]
            if let index, current[index].observedAt >= flight.observedAt { continue }
            guard let point = flight.position(at: date),
                  views.contains(where: { $0.bounds.contains($0.project(point)) }) else { continue }
            if let index { following[index] = flight }
            else { following.append(flight) }
        }
    }

    // A visible neighbor can itself become the next target before the next poll.
    mutating func acceptTarget(_ flight: Flight) {
        current = FollowSearch.merging([flight], into: current)
        following = FollowSearch.merging([flight], into: following)
    }

    mutating func discardNeighbors() {
        following = current
    }
}
