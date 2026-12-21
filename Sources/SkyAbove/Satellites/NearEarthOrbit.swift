import Foundation

/// Position-only implementation of the near-Earth branch of SGP4.
/// See Spacetrack Report 3 §6 and Vallado et al., AIAA 2006-6753.
/// Internal units are radians, minutes and WGS-72 Earth radii.
struct NearEarthOrbit: Sendable {
    private static let radius = 6_378.135
    private static let j2 = 1.082616e-3
    private static let j3OverJ2 = -2.53881e-6 / j2
    private static let j4 = -1.65597e-6
    private static let ke = 60 / sqrt(radius * radius * radius / 398_600.8)

    private let e0, i0, node0, perigee0, anomaly0: Double
    private let a0, n0, cosine, sine: Double
    private let anomalyRate, perigeeRate, nodeRate, nodeDrag: Double
    private let c1, c4, c5, eta, perigeeDrag, anomalyDrag: Double
    private let d2, d3, d4, t3, t4, t5: Double

    init?(revolutionsPerDay: Double, eccentricity e: Double, inclination: Double,
          node: Double, perigee: Double, anomaly: Double, bStar: Double) {
        guard (6...17).contains(revolutionsPerDay), (0..<1).contains(e),
              (0...180).contains(inclination), (0...360).contains(node),
              (0...360).contains(perigee), (0...360).contains(anomaly), bStar.isFinite else { return nil }

        e0 = e
        i0 = inclination * .pi / 180
        node0 = node * .pi / 180
        perigee0 = perigee * .pi / 180
        anomaly0 = anomaly * .pi / 180
        cosine = cos(i0)
        sine = sin(i0)
        let cos2 = cosine * cosine
        let cos4 = cos2 * cos2
        let beta2 = 1 - e * e
        let beta = sqrt(beta2)

        // Recover un-Kozai mean motion before deciding if deep-space terms are needed.
        let n = revolutionsPerDay * .pi / 720
        let axis = pow(Self.ke / n, 2.0 / 3)
        let correction = 0.75 * Self.j2 * (3 * cos2 - 1) / (beta2 * beta)
        let delta = correction / (axis * axis)
        let adjusted = axis * (1 - delta * (1.0 / 3 + delta * (1 + delta * 134 / 81)))
        n0 = n / (1 + correction / (adjusted * adjusted))
        guard 2 * .pi / n0 < 225 else { return nil }
        a0 = pow(Self.ke / n0, 2.0 / 3)
        let altitude = (a0 * (1 - e) - 1) * Self.radius
        guard altitude > 80 else { return nil }

        // Gravitational rates through the fourth zonal harmonic.
        let invP2 = 1 / pow(a0 * beta2, 2)
        let rate2 = 1.5 * Self.j2 * invP2 * n0
        let rate22 = 0.5 * Self.j2 * invP2 * rate2
        let rate4 = -0.46875 * Self.j4 * invP2 * invP2 * n0
        anomalyRate = n0 + 0.5 * rate2 * beta * (3 * cos2 - 1)
            + rate22 / 16 * beta * (13 - 78 * cos2 + 137 * cos4)
        perigeeRate = 0.5 * rate2 * (5 * cos2 - 1) + rate22 / 16 * (7 - 114 * cos2 + 395 * cos4)
            + rate4 * (3 - 36 * cos2 + 49 * cos4)
        nodeRate = cosine * (-rate2 + 0.5 * rate22 * (4 - 19 * cos2) + 2 * rate4 * (3 - 7 * cos2))

        // Atmospheric drag. Below 220 km SGP4 truncates higher-order terms.
        let boundary = max(20, min(78, altitude - 78))
        let s = 1 + boundary / Self.radius
        let xi = 1 / (a0 - s)
        eta = a0 * e * xi
        let eta2 = eta * eta
        let psi = 1 - eta2
        let base = pow((120 - boundary) * xi / Self.radius, 4)
        let factor = base * pow(psi, -3.5)
        let correction2 = 0.375 * Self.j2 * xi / psi * (3 * cos2 - 1) * (8 + 24 * eta2 + 3 * eta2 * eta2)
        c1 = bStar * n0 * factor * (a0 * (1 + 1.5 * eta2 + e * eta * (4 + eta2)) + correction2)
        nodeDrag = -3.5 * rate2 * cosine * beta2 * c1
        let latitudeTerm = 3 * (1 - 3 * cos2) * (1 + 1.5 * eta2 - e * eta * (2 + 0.5 * eta2))
        let apsisTerm = 0.75 * (1 - cos2) * (2 * eta2 - e * eta * (1 + eta2)) * cos(2 * perigee0)
        let dragScale = 2 * bStar * factor * a0 * beta2
        let dragShape = 2 * eta * (1 + e * eta) + 0.5 * (e + eta * eta2)
        c4 = n0 * dragScale * (dragShape - Self.j2 * xi / (a0 * psi) * (latitudeTerm + apsisTerm))

        let full = altitude >= 220
        let noncircular = full && e > 0.0001
        c5 = full ? dragScale * (1 + 2.75 * eta * (eta + e) + e * eta * eta2) : 0
        perigeeDrag = noncircular ? -2 * bStar * base * xi * Self.j3OverJ2 * n0 * sine * cos(perigee0) / e : 0
        anomalyDrag = noncircular ? -2 * bStar * base / (3 * e * eta) : 0
        let c12 = c1 * c1
        d2 = full ? 4 * a0 * xi * c12 : 0
        d3 = d2 * xi * c1 * (17 * a0 + s) / 3
        d4 = d2 * a0 * xi * xi * c12 * (221 * a0 + 31 * s) / 6
        t3 = full ? d2 + 2 * c12 : 0
        t4 = full ? 0.25 * (3 * d3 + 12 * c1 * d2 + 10 * c1 * c12) : 0
        t5 = full ? 0.2 * (3 * d4 + 12 * c1 * d3 + 6 * d2 * d2 + 30 * c12 * d2 + 15 * c12 * c12) : 0
    }

    /// The signed distance from the center's unit vector to the orbital
    /// plane is the sine of its angular separation from that great circle.
    struct SearchArea {
        private let longitude, sinLatitude, cosLatitude, limit: Double

        init(center: GeoPoint, radiusKM: Double, siderealAngle: Double) {
            longitude = center.longitude * .pi / 180 + siderealAngle
            sinLatitude = sin(center.latitude * .pi / 180)
            cosLatitude = cos(center.latitude * .pi / 180)
            limit = sin(min(.pi / 2, radiusKM / GeoPoint.earthRadius + 0.01))
        }

        fileprivate func excludes(_ orbit: NearEarthOrbit, node: Double, minutes t: Double) -> Bool {
            // Bound the eccentricity without solving for the anomaly. With
            // e <= 0.5 and axis >= 1, p > 0.748 and k < 0.001 below.
            // The combined inclination and node corrections are < 0.0023 rad.
            // Geodetic conversion adds < 0.0068 rad, covered by the 0.01 pad.
            guard limit < 1, abs(node) < 1e6,
                  abs(orbit.e0 - orbit.c4 * t) + 2 * abs(orbit.c5) <= 0.5 else { return false }
            let distance = sinLatitude * orbit.cosine + cosLatitude * orbit.sine * sin(node - longitude)
            return abs(distance) > limit
        }
    }

    func subpoint(minutes t: Double, siderealAngle: Double, near area: SearchArea? = nil) -> GeoPoint? {
        let node = node0 + t * (nodeRate + nodeDrag * t)
        if let area, area.excludes(self, node: node, minutes: t) { return nil }

        let mean = anomaly0 + anomalyRate * t
        let drift = perigeeDrag * t + anomalyDrag * (pow(1 + eta * cos(mean), 3) - pow(1 + eta * cos(anomaly0), 3))
        let perigee = perigee0 + perigeeRate * t - drift
        let scale = 1 - t * (c1 + t * (d2 + t * (d3 + t * d4)))
        let axis = a0 * scale * scale
        let e = e0 - c4 * t - c5 * (sin(mean + drift) - sin(anomaly0))
        guard (-0.001..<1).contains(e), scale > 0, axis >= 1 else { return nil }

        // Long-period terms, followed by the eccentric longitude solution.
        let eccentricity = max(e, 1e-6)
        let offset = -0.5 * Self.j3OverJ2 * sine / (axis * (1 - eccentricity * eccentricity))
        let ex = eccentricity * cos(perigee)
        let ey = eccentricity * sin(perigee) + offset
        let longitudeDrag = n0 * t * t * (1.5 * c1 + t * (t3 + t * (t4 + t * t5)))
        let correction = 0.5 * offset * ex * (3 + 5 * cosine) / max(1e-12, 1 + cosine)
        let u = (mean + drift + perigee + longitudeDrag + correction).remainder(dividingBy: 2 * .pi)
        var angle = u
        for _ in 0..<10 {
            let step = (u - angle + ex * sin(angle) - ey * cos(angle)) / (1 - ex * cos(angle) - ey * sin(angle))
            angle += max(-0.95, min(0.95, step))
            if abs(step) < 1e-12 { break }
        }

        // Osculating radius, argument of latitude, inclination and node.
        let beta = sqrt(1 - ex * ex - ey * ey)
        let p = axis * beta * beta
        let h = (ex * sin(angle) - ey * cos(angle)) / (1 + beta)
        let phase = atan2(sin(angle) - ey - ex * h, cos(angle) - ex + ey * h)
        let k = Self.j2 / (2 * p * p)
        let cos2 = cosine * cosine
        let radius = axis * (1 - ex * cos(angle) - ey * sin(angle))
        let r = radius * (1 - 1.5 * k * beta * (3 * cos2 - 1)) + 0.5 * k * p * (1 - cos2) * cos(2 * phase)
        guard r >= 1, r.isFinite else { return nil }
        let argument = phase - 0.25 * k * (7 * cos2 - 1) * sin(2 * phase)
        let inclination = i0 + 1.5 * k * cosine * sine * cos(2 * phase)
        let ascendingNode = node + 1.5 * k * cosine * sin(2 * phase)

        // TEME to Earth-fixed longitude, then WGS-84 geodetic latitude.
        let x = cos(argument)
        let y = sin(argument) * cos(inclination)
        let z = sin(argument) * sin(inclination) * r * Self.radius
        let horizontal = hypot(x, y) * r * Self.radius
        let lon = (ascendingNode + atan2(y, x) - siderealAngle).remainder(dividingBy: 2 * .pi)
        var lat = atan2(z, horizontal)
        let flatteningTerm = 0.00669437999014
        for _ in 0..<4 {
            let sinLat = sin(lat)
            let normal = 6_378.137 / sqrt(1 - flatteningTerm * sinLat * sinLat)
            lat = atan2(z + normal * flatteningTerm * sinLat, horizontal)
        }
        let point = GeoPoint(latitude: lat * 180 / .pi, longitude: lon * 180 / .pi)
        return point.isValid ? point : nil
    }
}
