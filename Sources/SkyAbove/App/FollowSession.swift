import Foundation
import Observation

/// Scoped to one independent display or the shared Span profile. Camera
/// samples stay out of SwiftUI and never overwrite the user's saved location.
@MainActor
@Observable
final class FollowSession {
    let target: FollowTarget
    @ObservationIgnored private(set) var camera: FollowCamera
    @ObservationIgnored private(set) var centering = false
    @ObservationIgnored private var catchUpUntil: Date?
    @ObservationIgnored private var lostAt: Date?
    private(set) var lost = false

    init(target: FollowTarget, camera: FollowCamera, enteringFrom origin: GeoPoint? = nil) {
        self.target = target
        if let origin, origin != camera.center {
            self.camera = FollowCamera(center: origin, next: camera.next, date: camera.date)
            centering = true
        } else {
            self.camera = camera
        }
    }

    func resume(after hold: TimeInterval) {
        guard hold > 0 else { return }
        camera = FollowCamera(center: camera.center, next: camera.next, date: camera.date.addingTimeInterval(hold))
        catchUpUntil = catchUpUntil?.addingTimeInterval(hold)
    }

    func update(_ sample: FollowCamera?, at date: Date, continuingIn map: Projection? = nil,
                recovering: Bool = false) {
        guard let sample else {
            if !lost {
                lostAt = date
                lost = true
            }
            camera = camera.stopped(at: date)
            centering = false
            catchUpUntil = nil
            return
        }
        let missing = lostAt.map { date.timeIntervalSince($0) }
        if lost {
            lost = false
            lostAt = nil
        }
        guard let map else {
            centering = false
            catchUpUntil = nil
            camera = sample
            return
        }
        if centering {
            // A poll can interrupt the first move before the object reaches
            // the middle. Keep both endpoints in the same moving viewport.
            let elapsed = date.timeIntervalSince(camera.date)
            if (0..<Tracking.animationInterval).contains(elapsed) {
                camera = FollowCamera(center: camera.stopped(at: date).center, next: sample.next, date: date)
                return
            }
            centering = false
        }
        if let missing {
            // Don't pan across the world after a sleep or long loss. Only
            // bridge a short absence while the old center is still nearby.
            let point = map.project(camera.center)
            guard (0...20).contains(missing), map.bounds.contains(point) else {
                camera = sample
                return
            }
            let distance = hypot(point.x - map.origin.x, point.y - map.origin.y)
            let limit = max(map.size.width, map.size.height) * 0.05
            catchUpUntil = date.addingTimeInterval(max(3, ceil(distance / limit)))
        }
        if let deadline = catchUpUntil, deadline > date {
            camera = sample.approaching(from: camera.stopped(at: date).center, in: map,
                                        remaining: deadline.timeIntervalSince(date))
            return
        }
        catchUpUntil = nil
        camera = sample.continuing(from: camera, in: map, aircraft: target.kind == .aircraft,
                                   recovering: recovering)
    }
}
