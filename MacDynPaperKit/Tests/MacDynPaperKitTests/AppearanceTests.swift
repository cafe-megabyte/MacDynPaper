import Foundation
import Testing
@testable import MacDynPaperKit

@Suite struct AppearanceScheduleTests {
    @Test func munichWinterSwitchesAtSunriseAndHalfAnHourBeforeSunset() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let t = AppearanceSchedule().transitions(on: day)
        try #require(t.count == 2)
        // NOAA for Munich, 4 Dec 2026: sunrise ≈ 07:46 CET, sunset ≈ 16:22 CET.
        #expect(t[0].mode == .light && abs(t[0].date.timeIntervalSince(utc(2026, 12, 4, 6, 46))) < 180)
        #expect(t[1].mode == .dark && abs(t[1].date.timeIntervalSince(utc(2026, 12, 4, 14, 52))) < 180)
        #expect(t[0].base == t[0].date)
        #expect(abs(t[1].base.timeIntervalSince(utc(2026, 12, 4, 15, 22))) < 180)
        #expect(t[1].base.timeIntervalSince(t[1].date) == Double(AppearanceSchedule.darkLead) * 60)
    }

    @Test func offsetsShiftTheSwitch() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let base = AppearanceSchedule().transitions(on: day)
        let shifted = AppearanceSchedule(lightOffset: 15, darkOffset: -25).transitions(on: day)
        try #require(shifted.count == 2)
        #expect(shifted[0].date.timeIntervalSince(base[0].date) == 15 * 60)
        #expect(shifted[1].date.timeIntervalSince(base[1].date) == -25 * 60)
        #expect(shifted[0].base == base[0].date)
    }

    @Test func currentAndNext() throws {
        let schedule = AppearanceSchedule()
        let noon = utc(2026, 12, 4, 11)
        #expect(schedule.current(at: noon, coordinate: munich)?.mode == .light)
        #expect(schedule.next(after: noon, coordinate: munich)?.mode == .dark)
        let night = utc(2026, 12, 4, 22)
        #expect(schedule.current(at: night, coordinate: munich)?.mode == .dark)
        let next = try #require(schedule.next(after: night, coordinate: munich))
        #expect(next.mode == .light && next.date > utc(2026, 12, 5, 6) && next.date < utc(2026, 12, 5, 7, 30))
        // Just after midnight the current mode comes from the previous solar day.
        #expect(schedule.current(at: utc(2026, 12, 4, 23, 30), coordinate: munich)?.mode == .dark)
    }

    @Test func polarDayAndNightStillSwitch() {
        for date in [utc(2026, 6, 21, 12), utc(2026, 12, 21, 12)] {
            let day = SolarDay.containing(date, at: tromso)
            let t = AppearanceSchedule().transitions(on: day)
            #expect(t.map(\.mode) == [.light, .dark])
            if t.count == 2 { #expect(t[0].date < day.noon && t[1].date > day.noon) }
        }
    }

    @Test func settingsDecodeWithoutAppearance() throws {
        let data = Data(#"{"locationMode":"automatic","hasLaunchedBefore":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(settings.appearance == AppearanceSettings())
        #expect(!settings.appearance.enabled)
    }
}
