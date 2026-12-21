import Foundation

/// A search result carries the observation needed to start a camera outside
/// the current map. Only its identity goes into the long-lived session.
enum FollowCandidate: Identifiable {
    case visible(FollowTarget)
    case flight(Flight)
    case satellite(Satellite)

    var target: FollowTarget {
        switch self {
        case .visible(let target): target
        case .flight(let flight): FollowTarget(flight: flight)
        case .satellite(let satellite): FollowTarget(satellite: satellite)
        }
    }

    var id: String { target.id }
}
