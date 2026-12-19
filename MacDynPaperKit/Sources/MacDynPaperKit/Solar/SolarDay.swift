import Foundation

/// One solar day at a place: from solar midnight to the next solar midnight (PLAN §6.1).
public struct SolarDay: Hashable, Sendable {
    public let coordinate: Coordinate
    /// Solar midnight that starts the day.
    public let start: Date
    /// Solar noon.
    public let noon: Date
    /// Solar midnight that ends the day.
    public let end: Date

    public let startAltitude: Double
    public let noonAltitude: Double
    public let endAltitude: Double

    /// The solar day that contains `date`.
    public static func containing(_ date: Date, at coordinate: Coordinate) -> SolarDay {
        let lon = coordinate.longitude
        let h = SolarCalculator.hourAngle(at: date, longitude: lon)
        let estimate = date.addingTimeInterval(-(h + 180) / 15 * 3_600)
        var start = SolarCalculator.instant(ofHourAngle: -180, near: estimate, longitude: lon)
        if start > date { start = SolarCalculator.instant(ofHourAngle: -180, near: start.addingTimeInterval(-86_400), longitude: lon) }
        var day = SolarDay(start: start, coordinate: coordinate)
        if day.end <= date {
            day = SolarDay(start: day.end, coordinate: coordinate)
        }
        return day
    }

    /// The day after this one.
    public var next: SolarDay { SolarDay(start: end, coordinate: coordinate) }

    private init(start: Date, coordinate: Coordinate) {
        let lon = coordinate.longitude
        self.coordinate = coordinate
        self.start = start
        self.noon = SolarCalculator.instant(ofHourAngle: 0, near: start.addingTimeInterval(12 * 3_600), longitude: lon)
        self.end = SolarCalculator.instant(ofHourAngle: -180, near: start.addingTimeInterval(24 * 3_600), longitude: lon)
        startAltitude = SolarCalculator.position(at: start, coordinate: coordinate).altitude
        noonAltitude = SolarCalculator.position(at: noon, coordinate: coordinate).altitude
        endAltitude = SolarCalculator.position(at: end, coordinate: coordinate).altitude
    }

    /// Phase mapper for one half. `nil` if the day is degenerate (near the poles).
    public func mapper(for half: SolarPhase.Half) -> PhaseMapper? {
        PhaseMapper(minimum: half == .rising ? startAltitude : endAltitude, maximum: noonAltitude)
    }

    /// Whether every phase can be placed on this day.
    public var isSupported: Bool { mapper(for: .rising) != nil && mapper(for: .setting) != nil }

    public func contains(_ date: Date) -> Bool { date >= start && date < end }

    /// The instant at which an image with `phase` appears today. `nil` on unsupported days.
    public func time(for phase: SolarPhase) -> Date? {
        time(for: phase, dimming: nil)
    }

    /// The instant at which an image with `phase` appears today when the weather darkens the
    /// sky (PLAN §17): the felt altitude, not the real one, reaches the phase's altitude.
    public func time(for phase: SolarPhase, dimming: SkyDimming?) -> Date? {
        guard let mapper = mapper(for: phase.half) else { return nil }
        let target = mapper.altitude(forLevel: phase.level)
        // Altitude rises monotonically from start to noon and falls from noon to end.
        var lo = phase.half == .rising ? start : noon
        var hi = phase.half == .rising ? noon : end
        let rising = phase.half == .rising
        for _ in 0 ..< 48 {
            let mid = Date(timeIntervalSince1970: (lo.timeIntervalSince1970 + hi.timeIntervalSince1970) / 2)
            var alt = SolarCalculator.position(at: mid, coordinate: coordinate).altitude
            if let dimming { alt = dimming.effectiveAltitude(alt, at: mid) }
            if (alt < target) == rising { lo = mid } else { hi = mid }
            if hi.timeIntervalSince(lo) < 0.5 { break }
        }
        return Date(timeIntervalSince1970: (lo.timeIntervalSince1970 + hi.timeIntervalSince1970) / 2)
    }

    /// The phase of an instant within this day (clamped to the day). `nil` on unsupported days.
    public func phase(at date: Date) -> SolarPhase? {
        let clamped = min(max(date, start), end)
        let half: SolarPhase.Half = clamped < noon ? .rising : .setting
        guard let mapper = mapper(for: half) else { return nil }
        let altitude = SolarCalculator.position(at: clamped, coordinate: coordinate).altitude
        return SolarPhase(half: half, level: mapper.level(forAltitude: altitude))
    }

    /// Sun position at the time an image with `phase` appears today.
    public func position(for phase: SolarPhase) -> (time: Date, position: SunPosition)? {
        guard let t = time(for: phase) else { return nil }
        return (t, SolarCalculator.position(at: t, coordinate: coordinate))
    }

    /// Fraction of the day elapsed at `date`: 0 at the start, 0.5 at noon, 1 at the end.
    /// Piecewise linear so that noon is always exactly in the middle (used by the sun glyph).
    public func fraction(of date: Date) -> Double {
        if date <= noon {
            return 0.5 * date.timeIntervalSince(start) / noon.timeIntervalSince(start)
        }
        return 0.5 + 0.5 * date.timeIntervalSince(noon) / end.timeIntervalSince(noon)
    }
}

// MARK: - Calendar helpers (PLAN §6.4)

extension SolarDay {
    /// Calendar-date offset of `date` relative to the date of this day's noon:
    /// −1 (previous date), 0 or +1 (next date).
    public func dayOffset(of date: Date, calendar: Calendar = .current) -> Int {
        let a = calendar.startOfDay(for: noon), b = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    /// The instant within this solar day that shows the given wall-clock time, if any.
    public func instant(hour: Int, minute: Int, calendar: Calendar = .current) -> Date? {
        guard let base = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: noon) else { return nil }
        for offset in [0, -1, 1] {
            if let candidate = calendar.date(byAdding: .day, value: offset, to: base), contains(candidate) {
                return candidate
            }
        }
        return nil
    }
}

extension Date {
    /// Rounded to the nearest full minute. Projected times come from a bisection that may land
    /// a fraction of a second before the minute the user set; display them rounded (PLAN §6.4).
    public var roundedToMinute: Date {
        Date(timeIntervalSinceReferenceDate: (timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }
}
