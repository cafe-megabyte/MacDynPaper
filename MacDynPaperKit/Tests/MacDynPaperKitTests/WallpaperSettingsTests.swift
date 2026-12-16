import Foundation
import Testing
@testable import MacDynPaperKit

/// Copying settings from one wallpaper to others (PLAN §6.7).
@Suite struct WallpaperSettingsTests {
    /// Images named "0", "1", … with these positions in the day (0 and 2 = midnight, 1 = noon).
    func project(_ dayKeys: [Double]) -> WallpaperProject {
        var project = WallpaperProject(name: "Test")
        project.entries = dayKeys.enumerated().map { i, key in
            let phase = key <= 1 ? SolarPhase(half: .rising, level: key * 180 - 90)
                                 : SolarPhase(half: .setting, level: (2 - key) * 180 - 90)
            return ImageEntry(source: .file(name: "\(i)"), phase: phase)
        }
        return project
    }

    func dayKeys(_ project: WallpaperProject) -> [Double] {
        project.entries.map { ($0.phase.dayKey * 1000).rounded() / 1000 }
    }

    @Test func matchesImagesByTheirOrderInTheDay() {
        var source = project([1.5, 0.1, 1])
        source.lightEntryID = source.entries[0].id
        source.darkEntryID = source.entries[1].id
        // Stored in another order than the source.
        let target = project([0.2, 0.9, 1.6])
        let result = WallpaperSettings(of: source).applied(to: target, day: nil)
        #expect(dayKeys(result) == [0.1, 1, 1.5])
        #expect(result.lightEntryID == target.entries[2].id)
        #expect(result.darkEntryID == target.entries[0].id)
        // Nothing else changes.
        #expect(result.id == target.id && result.name == target.name)
        #expect(result.entries.map(\.source) == target.entries.map(\.source))
        #expect(result.entries.map(\.id) == target.entries.map(\.id))
    }

    @Test func automaticLightAndDarkStayAutomatic() {
        var target = project([0.2, 1])
        target.lightEntryID = target.entries[0].id
        target.darkEntryID = target.entries[1].id
        let result = WallpaperSettings(of: project([0.1, 1.1])).applied(to: target, day: nil)
        #expect(result.lightEntryID == nil && result.darkEntryID == nil)
    }

    /// Five minutes as a difference of day positions.
    let gap = 2.0 * 5 / (24 * 60)

    @Test func moreTimesThanImages() {
        var source = project([0.1, 0.8, 1.2, 1.6])
        source.lightEntryID = source.entries[1].id
        source.darkEntryID = source.entries[3].id
        var target = project([0.3, 1])
        target.darkEntryID = target.entries[0].id
        let result = WallpaperSettings(of: source).applied(to: target, day: nil)
        #expect(dayKeys(result) == [0.1, 0.8])
        #expect(result.lightEntryID == target.entries[1].id)
        // The dark image of the source has no counterpart.
        #expect(result.darkEntryID == target.entries[0].id)
    }

    @Test func laterImagesStayIfThereIsRoom() {
        let target = project([0.3, 1, 1.5, 1.501])
        let result = WallpaperSettings(of: project([0.1, 1.4])).applied(to: target, day: nil)
        #expect(dayKeys(result) == [0.1, 1.4, 1.5, 1.501])
        #expect(result.entries[2] == target.entries[2] && result.entries[3] == target.entries[3])
    }

    @Test func laterImagesMoveBackAsFarAsNeeded() {
        // The third and fourth would come before the second now, the fifth too soon after them.
        let target = project([0.3, 0.9, 1, 1.2, 1.5 + 2.5 * gap, 1.8])
        let result = WallpaperSettings(of: project([0.1, 1.5])).applied(to: target, day: nil)
        let expected = [0.1, 1.5, 1.5 + gap, 1.5 + 2 * gap, 1.5 + 3 * gap, 1.8]
        for (entry, key) in zip(result.entries, expected) { #expect(abs(entry.phase.dayKey - key) < 1e-6) }
        // Pasting again changes nothing.
        #expect(WallpaperSettings(of: project([0.1, 1.5])).applied(to: result, day: nil) == result)
    }

    @Test func spacingHoldsInRealTime() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let settings = WallpaperSettings(of: project([0.1, 1.7]))
        let result = settings.applied(to: project([0.2, 0.5, 1, 1.3, 1.5]), day: day)
        let times = try result.entries.map { try #require(day.time(for: $0.phase)) }
        for (a, b) in zip(times.dropFirst(), times.dropFirst(2)) {
            #expect(abs(b.timeIntervalSince(a) - PhaseRules.minimumSpacing) < 2)
        }
        #expect(settings.applied(to: result, day: day) == result)
    }

    @Test func goesOnAfterMidnight() {
        let source = project([0.5, 2 - 1.5 * gap])
        let result = WallpaperSettings(of: source).applied(to: project([0.2, 0.5, 1, 1.5]), day: nil)
        let expected = [0.5, 2 - 1.5 * gap, 2 - 0.5 * gap, 0.5 * gap]
        for (entry, key) in zip(result.entries, expected) { #expect(abs(entry.phase.dayKey - key) < 1e-6) }
    }

    @Test func sharesTheTimeIfThereIsTooLittle() {
        // Ten minutes for three images.
        let source = project([gap, 2 - gap])
        let result = WallpaperSettings(of: source).applied(to: project([0.2, 0.5, 1, 1.2, 1.5]), day: nil)
        let expected = [gap, 2 - gap, 2 - gap / 2, 0, gap / 2]
        for (entry, key) in zip(result.entries, expected) {
            let d = abs(entry.phase.dayKey - key)
            #expect(min(d, 2 - d) < 1e-6)
        }
    }

    @Test func nothingToMatch() {
        let empty = project([]), full = project([0.1, 1])
        #expect(WallpaperSettings(of: full).applied(to: empty, day: nil) == empty)
        #expect(WallpaperSettings(of: empty).applied(to: full, day: nil) == full)
    }

    @Test func ownSettingsChangeNothing() {
        let source = project([1.95, 0.05, 0.5, 1, 1.5])
        #expect(WallpaperSettings(of: source).applied(to: source, day: nil) == source)
    }

    @Test func nightImageOnTheOtherSideOfMidnight() {
        // The night image is the first of the day here and the last there, and vice versa.
        let early = project([0.05, 0.6, 1, 1.4]), late = project([1.95, 0.6, 1, 1.4])
        #expect(dayKeys(WallpaperSettings(of: early).applied(to: late, day: nil)) == [0.05, 0.6, 1, 1.4])
        #expect(dayKeys(WallpaperSettings(of: late).applied(to: early, day: nil)) == [1.95, 0.6, 1, 1.4])
    }

    @Test func dayImagesKeepTheirOrder() {
        // Shifted, the images would be nearer to the new times, but the morning image would end up last.
        let source = project([1.2, 1.3, 1.4, 1.5])
        #expect(dayKeys(WallpaperSettings(of: source).applied(to: project([0.25, 0.75, 1.25, 1.75]), day: nil)) == [1.2, 1.3, 1.4, 1.5])
    }
}
