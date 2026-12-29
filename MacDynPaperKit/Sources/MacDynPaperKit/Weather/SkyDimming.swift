import Foundation

/// One observation or forecast of the sky at a place (PLAN §17).
public struct SkySample: Codable, Hashable, Sendable {
    public var date: Date
    /// Measured (station, satellite) rather than forecast.
    public var observed: Bool
    /// Fractions 0 … 1.
    public var cloudCover: Double?
    public var lowClouds: Double?
    public var midClouds: Double?
    public var highClouds: Double?
    /// Fraction 0 … 1 of fog.
    public var fog: Double?
    /// Meters.
    public var visibility: Double?
    /// Millimeters per hour.
    public var precipitation: Double?
    /// Global horizontal irradiance in W/m²: the mean over `radiationPeriod` seconds that end at
    /// `date`, or the instantaneous value if the period is 0.
    public var radiation: Double?
    public var radiationPeriod: TimeInterval

    public init(date: Date, observed: Bool, cloudCover: Double? = nil, lowClouds: Double? = nil,
                midClouds: Double? = nil, highClouds: Double? = nil, fog: Double? = nil, visibility: Double? = nil,
                precipitation: Double? = nil, radiation: Double? = nil, radiationPeriod: TimeInterval = 0) {
        self.date = date
        self.observed = observed
        self.cloudCover = cloudCover
        self.lowClouds = lowClouds
        self.midClouds = midClouds
        self.highClouds = highClouds
        self.fog = fog
        self.visibility = visibility
        self.precipitation = precipitation
        self.radiation = radiation
        self.radiationPeriod = radiationPeriod
    }
}

/// How much the weather darkens the sky, as a lower "felt" sun (PLAN §17).
///
/// The weather gives a factor by which it is darker than under a clear sky: from measured or
/// forecast radiation where the sun is high enough, otherwise from the clouds. Around the horizon
/// the clear sky gets darker by about `gradient` per degree the sun sinks, so the factor equals
/// a sun lower by `log(factor) / log(gradient)` degrees. That shift applies in full around
/// sunrise and sunset and fades out towards the day and the night: at noon the weather does not
/// change which image is due.
public struct SkyDimming: Hashable, Sendable {
    /// Brightness ratio of the clear sky per degree of sun altitude near the horizon: about
    /// 700 lx at sunset and 3 lx at −6°.
    public static let gradient = 2.2
    /// Darker than this is not counted.
    public static let maximumFactor = 20.0
    /// Largest shift in degrees. Keeps the felt altitude monotonic in the real one.
    public static let maximumShift = 4.0
    /// Clear-sky radiation below this is too small to compare with (sun below about 5°).
    static let minimumClearRadiation = 50.0
    /// How fast the difference between the last observation and the forecast fades.
    static let blendTime: TimeInterval = 90 * 60

    public let coordinate: Coordinate
    public let samples: [SkySample]
    private let observedSeries: Series
    private let forecastSeries: Series
    private let lastObserved: Date?

    public init(coordinate: Coordinate, samples: [SkySample]) {
        self.coordinate = coordinate
        self.samples = samples.sorted { $0.date < $1.date }
        let points = self.samples.map { Self.points(for: $0, at: coordinate) }
        observedSeries = Series(points: zip(self.samples, points).filter { $0.0.observed }.flatMap(\.1))
        forecastSeries = Series(points: zip(self.samples, points).filter { !$0.0.observed }.flatMap(\.1))
        lastObserved = observedSeries.last
    }

    // MARK: - Queries

    /// How many times darker than a clear sky it is at `date` (1 = clear or unknown).
    public func factor(at date: Date) -> Double {
        exp(logFactor(at: date))
    }

    /// How many degrees lower the sun feels at `date`, before fading towards day and night.
    public func shift(at date: Date) -> Double {
        min(Self.maximumShift, logFactor(at: date) / log(Self.gradient))
    }

    /// The altitude a clear sky would have the brightness of now: `altitude` lowered by the
    /// shift, in full from −8° to +5°, fading out to +12° and −18°.
    public func effectiveAltitude(_ altitude: Double, at date: Date) -> Double {
        altitude - Self.weight(altitude) * shift(at: date)
    }

    /// Whether there is weather data for `date` at all.
    public func covers(_ date: Date) -> Bool {
        observedSeries.value(at: date) != nil || forecastSeries.value(at: date) != nil
    }

    static func weight(_ altitude: Double) -> Double {
        switch altitude {
        case 12...: 0
        case 5 ..< 12: (12 - altitude) / 7
        case -8 ..< 5: 1
        case -18 ..< -8: (altitude + 18) / 10
        default: 0
        }
    }

    private func logFactor(at date: Date) -> Double {
        let observed = observedSeries.value(at: date)
        let value: Double?
        if let lastObserved, let observed, date <= lastObserved.addingTimeInterval(15 * 60) {
            value = observed
        } else if let forecast = forecastSeries.value(at: date) {
            // Carry the forecast's error at the last observation forward, fading.
            if let lastObserved, date > lastObserved, let o = observedSeries.value(at: lastObserved),
               let f = forecastSeries.value(at: lastObserved) {
                value = forecast + (o - f) * exp(-date.timeIntervalSince(lastObserved) / Self.blendTime)
            } else {
                value = forecast
            }
        } else {
            value = observed
        }
        return min(log(Self.maximumFactor), max(0, value ?? 0))
    }

    // MARK: - From weather to darkness

    /// Log darkness factors a sample gives: one from radiation, one from the clouds.
    static func points(for sample: SkySample, at coordinate: Coordinate) -> [Series.Point] {
        var points: [Series.Point] = []
        if let radiation = sample.radiation {
            let start = sample.date.addingTimeInterval(-sample.radiationPeriod)
            let clear = clearSkyRadiation(from: start, to: sample.date, at: coordinate)
            if clear >= minimumClearRadiation {
                let ratio = min(1, max(1 / maximumFactor, radiation / clear))
                let middle = start.addingTimeInterval(sample.radiationPeriod / 2)
                points.append(.init(date: middle, value: -log(ratio), kind: .radiation))
            }
        }
        if let factor = cloudFactor(for: sample) {
            points.append(.init(date: sample.date, value: log(factor), kind: .clouds))
        }
        return points
    }

    /// Darkness factor from clouds, fog and rain; `nil` without cloud data.
    ///
    /// Low clouds count in full, middle ones mostly, high ones (thin cirrus) little. The cover
    /// gives the share of clear-sky light by Kasten and Czeplak (1980): `1 − 0.75 · N^3.4`, at
    /// most 4 times darker. Fog and rain darken further.
    static func cloudFactor(for sample: SkySample) -> Double? {
        let cover: Double
        if sample.lowClouds != nil || sample.midClouds != nil || sample.highClouds != nil {
            let l = clamp01(sample.lowClouds ?? 0), m = clamp01(sample.midClouds ?? 0), h = clamp01(sample.highClouds ?? 0)
            cover = 1 - (1 - l) * (1 - 0.7 * m) * (1 - 0.2 * h)
        } else if let total = sample.cloudCover {
            cover = clamp01(total)
        } else {
            return nil
        }
        var factor = 1 / (1 - 0.75 * pow(cover, 3.4))
        var fog = clamp01(sample.fog ?? 0)
        if let visibility = sample.visibility { fog = max(fog, clamp01((2_000 - visibility) / 1_000)) }
        factor *= 1 + fog
        if let rain = sample.precipitation { factor *= 1 + min(4, max(0, rain)) / 8 }
        return factor
    }

    /// Mean clear-sky global radiation in W/m² (Haurwitz 1945) over an interval, or at an instant.
    static func clearSkyRadiation(from start: Date, to end: Date, at coordinate: Coordinate) -> Double {
        let span = end.timeIntervalSince(start)
        let steps = span > 0 ? max(1, Int(span / 600)) : 0
        var sum = 0.0
        for i in 0 ... steps {
            let t = steps == 0 ? end : start.addingTimeInterval(span * Double(i) / Double(steps))
            let s = sin(SolarCalculator.position(at: t, coordinate: coordinate).altitude * .pi / 180)
            if s > 0.01 { sum += 1_098 * s * exp(-0.057 / s) }
        }
        return sum / Double(steps + 1)
    }

    private static func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }

    // MARK: - Interpolation

    /// Log darkness over time: radiation where it is near, otherwise clouds.
    struct Series: Hashable, Sendable {
        struct Point: Hashable, Sendable {
            enum Kind: Hashable, Sendable { case radiation, clouds }
            var date: Date
            var value: Double
            var kind: Kind
        }

        let radiation: [Point]
        let clouds: [Point]

        init(points: [Point]) {
            radiation = points.filter { $0.kind == .radiation }.sorted { $0.date < $1.date }
            clouds = points.filter { $0.kind == .clouds }.sorted { $0.date < $1.date }
        }

        var last: Date? { [radiation.last?.date, clouds.last?.date].compactMap { $0 }.max() }

        func value(at date: Date) -> Double? {
            Self.interpolate(radiation, at: date, gap: 2 * 3_600, hold: 45 * 60)
                ?? Self.interpolate(clouds, at: date, gap: 7 * 3_600, hold: 2 * 3_600)
        }

        /// Linear between neighbors at most `gap` apart; the nearest value within `hold` beyond the ends.
        static func interpolate(_ points: [Point], at date: Date, gap: TimeInterval, hold: TimeInterval) -> Double? {
            guard let first = points.first, let last = points.last else { return nil }
            if date <= first.date { return first.date.timeIntervalSince(date) <= hold ? first.value : nil }
            if date >= last.date { return date.timeIntervalSince(last.date) <= hold ? last.value : nil }
            guard let i = points.firstIndex(where: { $0.date > date }) else { return nil }
            let a = points[i - 1], b = points[i]
            let span = b.date.timeIntervalSince(a.date)
            if span > gap {
                if date.timeIntervalSince(a.date) <= hold { return a.value }
                if b.date.timeIntervalSince(date) <= hold { return b.value }
                return nil
            }
            return a.value + (b.value - a.value) * date.timeIntervalSince(a.date) / span
        }
    }
}
