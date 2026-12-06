import Foundation

/// "When in the day" an image should appear, independent of date and place (PLAN §6.1).
public struct SolarPhase: Codable, Hashable, Sendable, Comparable {
    public enum Half: String, Codable, Sendable {
        /// Solar midnight → solar noon.
        case rising
        /// Solar noon → next solar midnight.
        case setting
    }

    public var half: Half
    /// Canonical elevation in −90 … +90.
    public var level: Double

    public init(half: Half, level: Double) {
        self.half = half
        self.level = min(90, max(-90, level))
    }

    public static let noon = SolarPhase(half: .rising, level: 90)
    public static let midnight = SolarPhase(half: .rising, level: -90)

    /// Position in the solar day as a fraction-like key: 0 = solar midnight (start),
    /// 1 = noon, 2 = next solar midnight. Used for sorting and gap finding.
    public var dayKey: Double {
        let fraction = (level + 90) / 180
        switch half {
        case .rising: return fraction
        case .setting: return 2 - fraction
        }
    }

    public static func < (lhs: SolarPhase, rhs: SolarPhase) -> Bool {
        lhs.dayKey < rhs.dayKey
    }

    /// Coarse band for display.
    public enum Band: String, Sendable { case night, twilight, day }

    public var band: Band {
        if level >= 0 { return .day }
        if level >= -18 { return .twilight }
        return .night
    }
}
