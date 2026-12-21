import Foundation

enum SatelliteError: LocalizedError, Equatable {
    case unreadable
    case noCurrentOrbits
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable: "CelesTrak returned an unreadable catalog."
        case .noCurrentOrbits: "No recent near-Earth orbits. Check the Mac’s clock."
        case .httpStatus(let status): "CelesTrak HTTP \(status). Requests paused until relaunch."
        }
    }
}
