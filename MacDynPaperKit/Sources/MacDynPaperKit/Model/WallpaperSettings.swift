import Foundation

/// The settings of a wallpaper that can be copied to others (PLAN §6.7): when each image appears,
/// and which one is for light and dark mode. Images are matched by their order in the day. If the
/// numbers of images differ, the settings reach as far as there are both images and times.
public struct WallpaperSettings: Hashable, Sendable {
    /// In the order of the day.
    let phases: [SolarPhase]
    /// Positions in `phases`; `nil` means chosen automatically.
    let light: Int?
    let dark: Int?

    public var imageCount: Int { phases.count }

    public init(of project: WallpaperProject) {
        let entries = project.sortedEntries
        phases = entries.map(\.phase)
        light = entries.firstIndex { $0.id == project.lightEntryID }
        dark = entries.firstIndex { $0.id == project.darkEntryID }
    }

    /// `project` with these settings.
    ///
    /// - More times than images: the last times are left out. If the light or dark image is among
    ///   them, the project keeps its own choice.
    /// - More images than times: the last images keep their times, unless they would no longer come
    ///   at least ``PhaseRules/minimumSpacing`` after the image before them on `day`; then they
    ///   move back just as far as needed.
    public func applied(to project: WallpaperProject, day: SolarDay?) -> WallpaperProject {
        let entries = project.sortedEntries
        let count = min(entries.count, phases.count)
        guard count > 0 else { return project }
        // With different numbers, the first image always goes to the first time.
        let shift = entries.count == phases.count ? shift(for: entries.map(\.phase)) : 0
        // Position in `phases` → image.
        var ids: [Int: UUID] = [:]
        var changed: [UUID: SolarPhase] = [:]
        for (i, entry) in entries.prefix(count).enumerated() {
            let position = (i + shift) % count
            ids[position] = entry.id
            changed[entry.id] = phases[position]
        }
        let rest = entries.dropFirst(count)
        for (entry, phase) in zip(rest, Self.makeRoom(for: rest.map(\.phase), after: Array(phases.prefix(count)), day: day)) {
            changed[entry.id] = phase
        }

        var result = project
        for i in result.entries.indices {
            if let phase = changed[result.entries[i].id] { result.entries[i].phase = phase }
        }
        func choice(_ position: Int?, current: UUID?) -> UUID? {
            guard let position else { return nil }
            return ids[position] ?? current
        }
        result.lightEntryID = choice(light, current: project.lightEntryID)
        result.darkEntryID = choice(dark, current: project.darkEntryID)
        return result
    }

    /// `rest`, moved back as far as needed to follow `pasted` with the minimum spacing. What is
    /// far enough away stays exactly as it is. If the day ends first, it goes on after midnight, up
    /// to the first pasted image; if even that is too short, the images share the time evenly.
    private static func makeRoom(for rest: [SolarPhase], after pasted: [SolarPhase], day: SolarDay?) -> [SolarPhase] {
        guard let first = pasted.first, let last = pasted.last else { return rest }
        let clock = Clock(day: day)
        let spacing = PhaseRules.minimumSpacing
        var result = rest
        var previous = clock.seconds(last)
        for i in rest.indices {
            // Times are only exact to about a second.
            if clock.seconds(rest[i]) >= previous + spacing - 1 { return result }
            previous += spacing
            result[i] = clock.phase(previous)
        }
        let start = clock.seconds(last), gap = clock.seconds(first) + clock.length - start
        if previous > start + gap - spacing + 1 {
            for i in rest.indices { result[i] = clock.phase(start + gap * Double(i + 1) / Double(rest.count + 1)) }
        }
        return result
    }

    /// Phases as seconds since the start of `day`, or of a day of 24 hours if there is none.
    private struct Clock {
        private let day: SolarDay?
        let length: TimeInterval

        init(day: SolarDay?) {
            self.day = day?.isSupported == true ? day : nil
            length = self.day.map { $0.end.timeIntervalSince($0.start) } ?? 86_400
        }

        func seconds(_ phase: SolarPhase) -> TimeInterval {
            if let day, let time = day.time(for: phase) { return time.timeIntervalSince(day.start) }
            return phase.dayKey / 2 * length
        }

        /// Times after the end of the day go on at its start.
        func phase(_ seconds: TimeInterval) -> SolarPhase {
            let seconds = seconds.truncatingRemainder(dividingBy: length)
            if let day, let phase = day.phase(at: day.start.addingTimeInterval(seconds)) { return phase }
            let key = seconds / length * 2
            return key <= 1 ? SolarPhase(half: .rising, level: key * 180 - 90)
                            : SolarPhase(half: .setting, level: (2 - key) * 180 - 90)
        }
    }

    /// How far to shift the images against `phases`. Usually 0: the first goes to the first. But
    /// a night image may come just before midnight in one wallpaper (last of the day) and just
    /// after it in the other (first of the day); without a shift, every image would then get its
    /// neighbor's time. Only night images may cross midnight this way.
    private func shift(for others: [SolarPhase]) -> Int {
        let count = phases.count
        func distance(_ shift: Int) -> Double {
            others.indices.reduce(0) { sum, i in
                let d = abs(others[i].dayKey - phases[(i + shift) % count].dayKey)
                return sum + min(d, 2 - d)
            }
        }
        func crossesOnlyAtNight(_ shift: Int) -> Bool {
            // Either the last `shift` images move to the front, or the first `count - shift` to the end.
            let toFront = (count - shift ..< count), toEnd = (0 ..< count - shift)
            return [toFront, toEnd].contains { range in
                range.allSatisfy { others[$0].band == .night && phases[($0 + shift) % count].band == .night }
            }
        }
        var best = (shift: 0, distance: distance(0))
        for shift in 1 ..< max(count, 1) where crossesOnlyAtNight(shift) {
            let d = distance(shift)
            if d < best.distance - 1e-9 { best = (shift, d) }
        }
        return best.shift
    }
}
