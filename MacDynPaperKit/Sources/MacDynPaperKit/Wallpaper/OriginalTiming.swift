import Foundation

/// When the imported file itself would show an image, kept for comparison in the year
/// preview (PLAN §6.2, §12). Images added later have none.
public enum OriginalTiming: Codable, Hashable, Sendable {
    /// `solar`: the stored sun position. macOS shows it per `MacOSSun`.
    case sun(altitude: Double, azimuth: Double)
    /// `h24`: a fixed local clock time, in seconds after midnight.
    case clock(secondsOfDay: Double)

    public struct Moment: Hashable, Sendable {
        public var time: Date
        /// Altitude difference between macOS' sun at `time` and the stored position, in degrees
        /// (0 for `.clock`).
        public var miss: Double
    }

    /// Within this altitude difference the sun counts as having reached the stored position.
    public static let reachedWithin = 3.0

    /// Simulates the original file on `day` the way macOS evaluates it (`MacOSSun`: the sun of `model`,
    /// nearest altitude in the current half) and returns, per entry, the moment the image fits
    /// best **while macOS shows it**: for `.sun` the instant of smallest altitude difference
    /// among the minutes in which macOS picks this image; for `.clock` the stored wall-clock
    /// time. Without a location, the macOS sun uses the UTC offset `timeZone` has at the day's noon.
    ///
    /// Entries without `original` don't take part. An entry with `.sun` that is missing from
    /// the result is not shown by the original on this day. Imported images deleted from the
    /// project no longer compete, so the simulation is exact only while all of them remain.
    public static func moments(for entries: [ImageEntry], on day: SolarDay,
                               model sunModel: MacOSSun.Model = .timeZoneMeridian,
                               calendar: Calendar = .current, timeZone: TimeZone = .current) -> [UUID: Moment] {
        var result: [UUID: Moment] = [:]
        var stored: [(id: UUID, position: SunPosition)] = []
        for entry in entries {
            switch entry.original {
            case let .sun(altitude, azimuth):
                stored.append((entry.id, SunPosition(altitude: altitude, azimuth: azimuth)))
            case let .clock(seconds):
                result[entry.id] = clockMoment(seconds, on: day, calendar: calendar)
            case nil:
                break
            }
        }
        guard !stored.isEmpty else { return result }

        // Minute by minute: which stored position macOS picks, and how near it is.
        let model = MacOSSun.coordinate(at: day.noon, model: sunModel, timeZone: timeZone)
        let positions = stored.map(\.position)
        let length = day.end.timeIntervalSince(day.start)
        var best: [Int: (time: Date, distance: Double)] = [:]
        for k in 0 ... Int(length / 60) {
            let t = day.start.addingTimeInterval(min(Double(k) * 60, length))
            let sun = SolarCalculator.position(at: t, coordinate: model)
            guard let winner = MacOSSun.select(positions, sun: sun) else { continue }
            let d = abs(sun.altitude - positions[winner].altitude)
            if d < best[winner]?.distance ?? .infinity { best[winner] = (t, d) }
        }

        // Refine each best minute to the second around its sample.
        for (i, sample) in best {
            let target = stored[i].position
            func distance(_ t: Date) -> Double {
                abs(SolarCalculator.position(at: t, coordinate: model).altitude - target.altitude)
            }
            var lo = max(sample.time.addingTimeInterval(-60), day.start)
            var hi = min(sample.time.addingTimeInterval(60), day.end)
            let g = (sqrt(5.0) - 1) / 2
            while hi.timeIntervalSince(lo) > 1 {
                let span = hi.timeIntervalSince(lo)
                let a = hi.addingTimeInterval(-g * span), b = lo.addingTimeInterval(g * span)
                if distance(a) < distance(b) { hi = b } else { lo = a }
            }
            let t = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
            let d = distance(t)
            result[stored[i].id] = d <= sample.distance ? Moment(time: t, miss: d)
                                                        : Moment(time: sample.time, miss: sample.distance)
        }
        return result
    }

    static func clockMoment(_ seconds: Double, on day: SolarDay, calendar: Calendar) -> Moment? {
        let s = Int(seconds.rounded())
        guard let base = day.instant(hour: s / 3600 % 24, minute: s / 60 % 60, calendar: calendar) else { return nil }
        return Moment(time: base.addingTimeInterval(Double(s % 60)), miss: 0)
    }

}
