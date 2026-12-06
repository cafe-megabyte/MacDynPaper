import Foundation

/// Fits a single real sun path (latitude + declination) to a set of `(altitude, azimuth)`
/// points from `solar` metadata, and derives each point's hour angle (PLAN §6.2).
public struct SunPathFit: Sendable {
    public let latitude: Double
    public let declination: Double
    /// Root-mean-square deviation of the per-point declinations, in degrees.
    public let rms: Double
    /// Hour angle per input point, in −180 ..< 180 (negative = before noon).
    public let hourAngles: [Double]

    /// Fits that deviate more than this are treated as hand-made metadata.
    public static let acceptableRMS = 2.0

    public var isAcceptable: Bool { rms <= Self.acceptableRMS }

    /// Reference noon altitude of the fitted day.
    public var maximumAltitude: Double { 90 - abs(latitude - declination) }
    /// Reference midnight altitude of the fitted day.
    public var minimumAltitude: Double { -(90 - abs(latitude + declination)) }

    /// Returns `nil` for fewer than three points.
    public init?(points: [SunPosition]) {
        guard points.count >= 3 else { return nil }

        func spread(_ phi: Double) -> (variance: Double, mean: Double) {
            let decs = points.map { Self.solve($0, latitude: phi).declination }
            let mean = decs.reduce(0, +) / Double(decs.count)
            let variance = decs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(decs.count)
            return (variance, mean)
        }

        // Coarse grid, then golden-section refinement around the best cell.
        var best = -89.5
        var bestVariance = Double.infinity
        for step in 0 ... 358 {
            let phi = -89.5 + Double(step) * 0.5
            let v = spread(phi).variance
            if v < bestVariance { bestVariance = v; best = phi }
        }
        var a = max(-89.99, best - 0.5), b = min(89.99, best + 0.5)
        let g = (sqrt(5) - 1) / 2
        for _ in 0 ..< 60 {
            let c = b - g * (b - a), d = a + g * (b - a)
            if spread(c).variance < spread(d).variance { b = d } else { a = c }
        }
        let phi = (a + b) / 2
        let (variance, mean) = spread(phi)

        latitude = phi
        declination = mean
        rms = sqrt(variance)
        hourAngles = points.map { Self.solve($0, latitude: phi).hourAngle }
    }

    /// Inverts the sun position for a given latitude: (altitude, azimuth) → (declination, hour angle).
    static func solve(_ p: SunPosition, latitude: Double) -> (declination: Double, hourAngle: Double) {
        let a = p.altitude.radians, z = p.azimuth.radians, phi = latitude.radians
        let sinDec = sin(phi) * sin(a) + cos(phi) * cos(a) * cos(z)
        let dec = asin(max(-1, min(1, sinDec))).degrees
        let h = atan2(-sin(z) * cos(a), cos(phi) * sin(a) - sin(phi) * cos(a) * cos(z)).degrees
        return (dec, h)
    }
}
