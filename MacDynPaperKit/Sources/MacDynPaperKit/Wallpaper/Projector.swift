import Foundation

/// Daily projection: phases → today's times and the `solar` metadata that makes macOS show
/// each image at its time (PLAN §6.3).
///
/// Each image is due around its time: it is shown from halfway after the previous image's
/// time to halfway before the next one's. macOS evaluates the sun of its own model (`MacOSSun`:
/// the real sun at its location, or a substitute sun without one), so the metadata describes
/// these display intervals on that model's sun path:
/// two stored positions per interval, the model sun just after its start and just before its
/// end, split where the model's half of the day changes. Between two stored positions of
/// different images, the model sun is nearer the one of the interval it is in, so macOS
/// switches exactly at the interval borders.
public enum Projector {
    public struct Item: Hashable, Sendable {
        public var entryID: UUID
        public var time: Date
        /// The real sun at `time` at the day's location.
        public var position: SunPosition
        /// How much later (negative: earlier) the weather makes this image due (PLAN §17).
        public var weatherShift: TimeInterval = 0
    }

    public struct Result: Sendable {
        public var day: SolarDay
        public var items: [Item]
        /// The positions written to the output, empty if the project isn't built yet.
        public var points: [SolarPoint]
        /// Base64 binary plist for `apple_desktop:solar`; `nil` if the project isn't built yet.
        public var solarBase64: String?

        public func item(for entryID: UUID) -> Item? { items.first { $0.entryID == entryID } }

        /// The entry shown at `date`: the one with the nearest time, counted around the clock.
        /// `nil` if `date` lies outside this day.
        public func currentEntryID(at date: Date) -> UUID? {
            guard day.contains(date) || date == day.end else { return nil }
            let length = day.end.timeIntervalSince(day.start)
            func distance(_ t: Date) -> Double {
                let d = abs(t.timeIntervalSince(date)).truncatingRemainder(dividingBy: length)
                return min(d, length - d)
            }
            return items.min { distance($0.time) < distance($1.time) }?.entryID
        }
    }

    /// Margin between an interval border and its stored positions.
    static let margin: TimeInterval = 1

    /// Projects every entry onto `day`. Returns `nil` on unsupported (polar) days. The stored
    /// positions follow macOS' sun `model`; without a location it uses the UTC offset `timeZone`
    /// has at the day's noon. With `dimming`, the times follow the weather (PLAN §17).
    public static func project(_ project: WallpaperProject, on day: SolarDay,
                               model: MacOSSun.Model = .timeZoneMeridian, timeZone: TimeZone = .current,
                               dimming: SkyDimming? = nil) -> Result? {
        guard day.isSupported else { return nil }
        var items: [Item] = []
        var indices: [Int?] = []
        for entry in project.sortedEntries {
            guard let clear = day.time(for: entry.phase) else { return nil }
            let time = dimming.flatMap { day.time(for: entry.phase, dimming: $0) } ?? clear
            let position = SolarCalculator.position(at: time, coordinate: day.coordinate)
            items.append(Item(entryID: entry.id, time: time, position: position, weatherShift: time.timeIntervalSince(clear)))
            indices.append(entry.masterIndex)
        }
        let order = items.indices.sorted { items[$0].time < items[$1].time }
        items = order.map { items[$0] }
        let masterIndices = order.map { indices[$0] }

        let built = masterIndices.compactMap { $0 }
        guard project.masterIsCurrent, !items.isEmpty, built.count == masterIndices.count else {
            return Result(day: day, items: items, points: [], solarBase64: nil)
        }
        let points = solarPoints(times: items.map(\.time), indices: built, on: day, model: model, timeZone: timeZone)
        var appearance: Appearance?
        if let l = project.effectiveLightEntry?.masterIndex, let d = project.effectiveDarkEntry?.masterIndex {
            appearance = Appearance(light: l, dark: d)
        }
        return Result(day: day, items: items, points: points,
                      solarBase64: DesktopMetadata.encodeSolar(appearance: appearance, points: points))
    }

    /// Stored positions for images due at `times` (sorted) with the given master indices.
    static func solarPoints(times: [Date], indices: [Int], on day: SolarDay,
                            model sunModel: MacOSSun.Model, timeZone: TimeZone) -> [SolarPoint] {
        let length = day.end.timeIntervalSince(day.start)
        let offsets = times.map { $0.timeIntervalSince(day.start) }
        let model = MacOSSun.coordinate(at: day.noon, model: sunModel, timeZone: timeZone)

        // Where macOS' half of the day changes: its solar noon and midnights inside the day.
        var cuts: [TimeInterval] = []
        for (angle, near) in [(0.0, day.noon), (180.0, day.start), (180.0, day.end)] {
            let t = SolarCalculator.instant(ofHourAngle: angle, near: near, longitude: model.longitude)
                .timeIntervalSince(day.start)
            if t > margin, t < length - margin, !cuts.contains(where: { abs($0 - t) < 60 }) { cuts.append(t) }
        }

        var points: [SolarPoint] = []
        func add(_ from: TimeInterval, _ to: TimeInterval, _ index: Int) {
            var bounds = [from] + cuts.filter { $0 > from && $0 < to }.sorted() + [to]
            bounds = bounds.map { min(max($0, 0), length) }
            for (a, b) in zip(bounds, bounds.dropFirst()) where b > a {
                let instants = b - a > 2 * margin ? [a + margin, b - margin] : [(a + b) / 2]
                for t in instants {
                    let p = SolarCalculator.position(at: day.start.addingTimeInterval(t), coordinate: model)
                    points.append(SolarPoint(altitude: p.altitude, azimuth: p.azimuth, index: index))
                }
            }
        }
        let n = offsets.count
        for k in 0 ..< n {
            let previous = k > 0 ? offsets[k - 1] : offsets[n - 1] - length
            let next = k < n - 1 ? offsets[k + 1] : offsets[0] + length
            let from = (previous + offsets[k]) / 2, to = (offsets[k] + next) / 2
            // Unroll the interval onto 0 ..< length; it may wrap around the day's borders.
            if from < 0 {
                add(from + length, length, indices[k])
                add(0, to, indices[k])
            } else if to > length {
                add(from, length, indices[k])
                add(0, to - length, indices[k])
            } else {
                add(from, to, indices[k])
            }
        }
        return points
    }
}

/// Phase rules for editing (PLAN §6.4, §6.5).
public enum PhaseRules {
    /// Two images closer than this are rejected.
    public static let minimumSpacing: TimeInterval = 5 * 60

    public enum EditError: Error, Equatable {
        case outsideDay
        case tooClose(to: UUID)
        case unsupportedDay
    }

    /// The phase for showing an entry at `time` today, or an error if it would collide.
    public static func phase(for time: Date, entryID: UUID?, in project: WallpaperProject, on day: SolarDay) throws(EditError) -> SolarPhase {
        guard day.contains(time) || time == day.end else { throw .outsideDay }
        guard let phase = day.phase(at: time) else { throw .unsupportedDay }
        for other in project.entries where other.id != entryID {
            guard let t = day.time(for: other.phase) else { continue }
            if abs(t.timeIntervalSince(time)) < minimumSpacing {
                throw .tooClose(to: other.id)
            }
        }
        return phase
    }

    /// Default phases for `count` new images (PLAN §6.5): the first image of a project goes to
    /// noon, the second to midnight, every further one into the middle of the largest gap.
    /// Uses today's times when a day is given, otherwise the canonical day position.
    public static func defaultPhases(count: Int, existing: [SolarPhase], day: SolarDay?) -> [SolarPhase] {
        var phases = existing
        var result: [SolarPhase] = []
        for _ in 0 ..< count {
            let next: SolarPhase
            if phases.isEmpty {
                next = .noon
            } else if phases.count == 1 {
                next = phases[0].dayKey < 0.5 || phases[0].dayKey > 1.5 ? .noon : .midnight
            } else if let day, day.isSupported {
                next = largestGap(phases, day: day)
            } else {
                next = largestCanonicalGap(phases)
            }
            phases.append(next)
            result.append(next)
        }
        return result
    }

    private static func largestGap(_ phases: [SolarPhase], day: SolarDay) -> SolarPhase {
        let length = day.end.timeIntervalSince(day.start)
        let offsets = phases.compactMap { day.time(for: $0)?.timeIntervalSince(day.start) }.sorted()
        guard let first = offsets.first, let last = offsets.last else { return .noon }
        var best = (gap: first + length - last, middle: last + (first + length - last) / 2)
        for (a, b) in zip(offsets, offsets.dropFirst()) where b - a > best.gap {
            best = (b - a, a + (b - a) / 2)
        }
        let middle = best.middle.truncatingRemainder(dividingBy: length)
        return day.phase(at: day.start.addingTimeInterval(middle)) ?? .noon
    }

    private static func largestCanonicalGap(_ phases: [SolarPhase]) -> SolarPhase {
        let keys = phases.map(\.dayKey).sorted()
        guard let first = keys.first, let last = keys.last else { return .noon }
        var best = (gap: first + 2 - last, middle: last + (first + 2 - last) / 2)
        for (a, b) in zip(keys, keys.dropFirst()) where b - a > best.gap {
            best = (b - a, a + (b - a) / 2)
        }
        let key = best.middle.truncatingRemainder(dividingBy: 2)
        return key <= 1
            ? SolarPhase(half: .rising, level: key * 180 - 90)
            : SolarPhase(half: .setting, level: (2 - key) * 180 - 90)
    }
}
