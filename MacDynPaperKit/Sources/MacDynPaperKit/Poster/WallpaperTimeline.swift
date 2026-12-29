import Foundation

/// Which image is due when, for a wallpaper that switches images itself (the iOS
/// poster). Same rule as ``Projector/Result/currentEntryID(at:)``, but as a list of slots that
/// goes on over the borders of the solar day, so the next change is always known.
public struct WallpaperTimeline: Sendable {
    public struct Slot: Hashable, Sendable {
        public var entryID: UUID
        public var start: Date
        /// When the next image is due.
        public var end: Date
    }

    /// Without gaps, in order; neighbors have different images.
    public let slots: [Slot]

    /// The slots around `date`: from the solar day before it to the day after it. `nil` without
    /// images or on days without a usable sun path (near the poles).
    public init?(project: WallpaperProject, coordinate: Coordinate, around date: Date, dimming: SkyDimming? = nil) {
        let today = SolarDay.containing(date, at: coordinate)
        let yesterday = SolarDay.containing(today.start.addingTimeInterval(-12 * 3_600), at: coordinate)
        var slots: [Slot] = []
        for day in [yesterday, today, today.next] {
            guard let result = Projector.project(project, on: day, dimming: dimming) else { return nil }
            slots += Self.slots(of: result)
        }
        self.init(merging: slots)
    }

    /// For testing: every image in turn, each for `interval`.
    public init?(cycling project: WallpaperProject, every interval: TimeInterval, around date: Date) {
        let entries = project.sortedEntries
        guard !entries.isEmpty, interval > 0 else { return nil }
        let current = Int((date.timeIntervalSince1970 / interval).rounded(.down))
        self.init(merging: (current - 1 ... current + entries.count).map { step in
            Slot(entryID: entries[step % entries.count].id,
                 start: Date(timeIntervalSince1970: Double(step) * interval),
                 end: Date(timeIntervalSince1970: Double(step + 1) * interval))
        })
    }

    private init?(merging slots: [Slot]) {
        var merged: [Slot] = []
        for slot in slots where slot.end > slot.start {
            if merged.last?.entryID == slot.entryID {
                merged[merged.count - 1].end = slot.end
            } else {
                merged.append(slot)
            }
        }
        guard !merged.isEmpty else { return nil }
        self.slots = merged
    }

    public func slot(at date: Date) -> Slot? { slots.first { $0.start <= date && date < $0.end } }

    /// The slots of one solar day. Images change halfway between their times, counted around the clock.
    private static func slots(of result: Projector.Result) -> [Slot] {
        let day = result.day, length = day.end.timeIntervalSince(day.start)
        let times = result.items.map { $0.time.timeIntervalSince(day.start) }
        guard let first = result.items.first, let last = result.items.last else { return [] }

        // The change from the last to the first image falls before or after midnight.
        let wrap = (times[times.count - 1] - length + times[0]) / 2
        var changes: [(at: TimeInterval, id: UUID)] = wrap > 0 ? [(0, last.entryID), (wrap, first.entryID)] : [(0, first.entryID)]
        for k in times.indices.dropFirst() {
            changes.append(((times[k - 1] + times[k]) / 2, result.items[k].entryID))
        }
        if wrap < 0 { changes.append((wrap + length, first.entryID)) }

        return changes.indices.map { k in
            Slot(entryID: changes[k].id,
                 start: day.start.addingTimeInterval(changes[k].at),
                 end: k + 1 < changes.count ? day.start.addingTimeInterval(changes[k + 1].at) : day.end)
        }
    }
}
