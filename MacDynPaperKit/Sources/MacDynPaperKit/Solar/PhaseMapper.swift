import Foundation

/// Maps between the canonical elevation scale (−90 … +90) and real altitudes (PLAN §6.1).
///
/// Canonical anchors −90 / −18 / 0 / +90 map to real altitudes `m` / `T` / `H` / `M`.
/// Where a day has a full twilight band, `T = −18°` and `H = 0°`. Otherwise the bands are
/// squeezed so that each keeps at least `minimumShare` of today's range, which keeps the
/// mapping continuous across seasons and strictly monotonic (invertible).
public struct PhaseMapper: Hashable, Sendable {
    public static let canonicalAnchors: [Double] = [-90, -18, 0, 90]
    public static let defaultMinimumShare = 0.05
    /// Days whose altitude range is smaller than this are unsupported (near the poles).
    public static let minimumRange = 0.5

    /// Real altitudes for the canonical anchors, ascending: `[m, T, H, M]`.
    public let realAnchors: [Double]

    public var minimum: Double { realAnchors[0] }
    public var twilight: Double { realAnchors[1] }
    public var horizon: Double { realAnchors[2] }
    public var maximum: Double { realAnchors[3] }

    /// Returns `nil` if the range `maximum − minimum` is below ``minimumRange``.
    public init?(minimum m: Double, maximum M: Double, minimumShare s: Double = defaultMinimumShare) {
        let r = M - m
        guard r >= Self.minimumRange else { return nil }
        let t = Self.clamp(-18, lower: m + s * r, upper: M - 2 * s * r)
        let h = Self.clamp(0, lower: t + s * r, upper: M - s * r)
        realAnchors = [m, t, h, M]
    }

    /// Canonical level → real altitude. Levels outside −90 … +90 are clamped.
    public func altitude(forLevel level: Double) -> Double {
        Self.interpolate(level, from: Self.canonicalAnchors, to: realAnchors)
    }

    /// Real altitude → canonical level. Altitudes outside today's range are clamped.
    public func level(forAltitude altitude: Double) -> Double {
        Self.interpolate(altitude, from: realAnchors, to: Self.canonicalAnchors)
    }

    private static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(value, lower), upper)
    }

    /// Piecewise-linear interpolation over ascending knots.
    private static func interpolate(_ x: Double, from xs: [Double], to ys: [Double]) -> Double {
        if x <= xs[0] { return ys[0] }
        for i in 1 ..< xs.count where x <= xs[i] {
            let span = xs[i] - xs[i - 1]
            guard span > 0 else { return ys[i] }
            return ys[i - 1] + (x - xs[i - 1]) / span * (ys[i] - ys[i - 1])
        }
        return ys[ys.count - 1]
    }
}
