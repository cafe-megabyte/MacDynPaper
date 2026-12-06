import Foundation
import Testing
@testable import MacDynPaperKit

let munich = Coordinate(latitude: 48.137, longitude: 11.575)
let hamburg = Coordinate(latitude: 53.551, longitude: 9.994)
let tromso = Coordinate(latitude: 69.649, longitude: 18.956)
let sydney = Coordinate(latitude: -33.869, longitude: 151.209)

func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
    var c = DateComponents()
    (c.year, c.month, c.day, c.hour, c.minute) = (y, mo, d, h, mi)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal.date(from: c)!
}

@Suite struct SolarCalculatorTests {
    // Reference values from the NOAA solar calculator (rounded).
    @Test func munichWinterNoon() {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        // Solar noon ≈ 11:03:50 UTC (12:03:50 CET), altitude ≈ 19.6°.
        #expect(abs(day.noon.timeIntervalSince(utc(2026, 12, 4, 11, 3)) - 50) < 60)
        #expect(abs(day.noonAltitude - 19.6) < 0.15)
        #expect(day.contains(utc(2026, 12, 4, 12)))
    }

    @Test func munichSummerNoon() {
        let day = SolarDay.containing(utc(2026, 6, 21, 12), at: munich)
        // Solar noon ≈ 11:15:30 UTC (13:15:30 CEST), altitude ≈ 65.3°.
        #expect(abs(day.noon.timeIntervalSince(utc(2026, 6, 21, 11, 15)) - 30) < 60)
        #expect(abs(day.noonAltitude - 65.3) < 0.15)
        // Solar midnight altitude ≈ −18.4°.
        #expect(abs(day.startAltitude - (-18.4)) < 0.2)
    }

    @Test func sunriseAzimuthAtEquinoxIsEast() {
        let date = utc(2026, 3, 20, 12)
        let p = SolarCalculator.position(latitude: 0, declination: 0, hourAngle: -90)
        #expect(abs(p.altitude) < 1e-9)
        #expect(abs(p.azimuth - 90) < 1e-9)
        #expect(SolarCalculator.position(at: date, coordinate: munich).altitude > 0)
    }

    @Test func southernHemisphereNoonIsNorth() {
        let day = SolarDay.containing(utc(2026, 12, 4, 3), at: sydney)
        let p = SolarCalculator.position(at: day.noon, coordinate: sydney)
        #expect(p.azimuth < 10 || p.azimuth > 350)
        #expect(p.altitude > 75)
    }

    @Test func solarDayBoundsAreMidnights() {
        for coordinate in [munich, sydney, tromso] {
            let day = SolarDay.containing(utc(2026, 9, 1, 7), at: coordinate)
            #expect(day.contains(utc(2026, 9, 1, 7)))
            #expect(abs(abs(SolarCalculator.hourAngle(at: day.start, longitude: coordinate.longitude)) - 180) < 0.01)
            #expect(abs(SolarCalculator.hourAngle(at: day.noon, longitude: coordinate.longitude)) < 0.01)
            #expect(day.next.start == day.end)
            #expect(abs(day.end.timeIntervalSince(day.start) - 86_400) < 60)
        }
    }

    @Test func timeAndPhaseRoundTrip() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        for minutes in stride(from: 10, to: 1_430, by: 37) {
            let t = day.start.addingTimeInterval(Double(minutes) * 60)
            let phase = try #require(day.phase(at: t))
            let back = try #require(day.time(for: phase))
            #expect(abs(back.timeIntervalSince(t)) < 2, "minute \(minutes)")
        }
    }
}

@Suite struct PhaseMapperTests {
    @Test func nominalAnchorsWhenTwilightBandExists() throws {
        let m = try #require(PhaseMapper(minimum: -65, maximum: 18))
        #expect(m.realAnchors == [-65, -18, 0, 18])
        #expect(m.altitude(forLevel: -6) == -6)   // twilight in absolute degrees
        #expect(abs(m.altitude(forLevel: 45) - 9) < 1e-9)
    }

    @Test func hamburgSummerSqueezesNightBand() throws {
        let m = try #require(PhaseMapper(minimum: -13.0, maximum: 59.9))
        #expect(abs(m.twilight - (-9.355)) < 0.01)
        #expect(m.horizon == 0)
    }

    @Test func polarDayAndNight() throws {
        let day = try #require(PhaseMapper(minimum: 3.09, maximum: 43.79))
        #expect(abs(day.twilight - 5.125) < 0.01)
        #expect(abs(day.horizon - 7.16) < 0.01)
        let night = try #require(PhaseMapper(minimum: -43.79, maximum: -3.09))
        #expect(night.twilight == -18)
        #expect(abs(night.horizon - (-5.125)) < 0.01)
    }

    @Test func degenerateRangeIsUnsupported() {
        #expect(PhaseMapper(minimum: 10, maximum: 10.3) == nil)
    }

    @Test func monotonicAndInvertible() throws {
        for (lo, hi) in [(-65.0, 18.0), (-13.0, 59.9), (3.09, 43.79), (-43.79, -3.09), (-1, 2)] {
            let m = try #require(PhaseMapper(minimum: lo, maximum: hi))
            var previous = -Double.infinity
            for level in stride(from: -90.0, through: 90, by: 0.5) {
                let a = m.altitude(forLevel: level)
                #expect(a > previous)
                #expect(abs(m.level(forAltitude: a) - level) < 1e-9)
                previous = a
            }
        }
    }

    @Test func continuousAcrossTheTwilightThreshold() throws {
        // Minimum altitude moving through −18° − 5 % of the range must not make levels jump.
        let a = try #require(PhaseMapper(minimum: -22.0, maximum: 60))
        let b = try #require(PhaseMapper(minimum: -21.9, maximum: 60))
        for level in stride(from: -90.0, through: 90, by: 5) {
            #expect(abs(a.altitude(forLevel: level) - b.altitude(forLevel: level)) < 0.2)
        }
    }
}

@Suite struct PhaseRulesTests {
    @Test func defaultPlacement() {
        let first = PhaseRules.defaultPhases(count: 2, existing: [], day: nil)
        #expect(first == [.noon, .midnight])
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let third = PhaseRules.defaultPhases(count: 1, existing: first, day: day)[0]
        // Largest gap between midnight and noon is symmetric; middle is 6 h after midnight.
        let t = day.time(for: third)!
        #expect(abs(t.timeIntervalSince(day.start) - 6 * 3_600) < 120 || abs(t.timeIntervalSince(day.noon) - 6 * 3_600) < 120)
    }

    @Test func collisionIsRejected() {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        var project = WallpaperProject(name: "t")
        let a = ImageEntry(source: .file(name: "a"), phase: .noon)
        project.entries = [a, ImageEntry(source: .file(name: "b"), phase: .midnight)]
        #expect(throws: PhaseRules.EditError.tooClose(to: a.id)) {
            _ = try PhaseRules.phase(for: day.noon.addingTimeInterval(120), entryID: nil, in: project, on: day)
        }
        #expect((try? PhaseRules.phase(for: day.noon.addingTimeInterval(600), entryID: nil, in: project, on: day)) != nil)
    }
}

@Suite struct TimeZoneLocationTests {
    @Test func parsesZoneTab() {
        let c = TimeZoneLocation.coordinate(for: "Europe/Berlin")
        #expect(c != nil)
        #expect(abs((c?.latitude ?? 0) - 52.5) < 0.1)
        #expect(abs((c?.longitude ?? 0) - 13.37) < 0.1)
        #expect(TimeZoneLocation.parse("-3352+15113")?.latitude ?? 0 < -33)
        #expect(abs((TimeZoneLocation.parse("+404251-0740023")?.longitude ?? 0) - (-74.0064)) < 0.001)
    }
}

@Suite struct CalendarHelperTests {
    @Test func berlinWinterMidnightIsPreviousDate() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let berlin = Coordinate(latitude: 52.5, longitude: 13.367)
        let day = SolarDay.containing(utc(2026, 12, 4, 10), at: berlin)
        #expect(day.dayOffset(of: day.start, calendar: cal) == -1)
        #expect(day.dayOffset(of: day.noon, calendar: cal) == 0)
        let t = try #require(day.instant(hour: 23, minute: 58, calendar: cal))
        #expect(day.dayOffset(of: t, calendar: cal) == -1)
        let u = try #require(day.instant(hour: 14, minute: 0, calendar: cal))
        #expect(cal.component(.hour, from: u) == 14 && day.contains(u))
    }

    /// A wall-clock time set by the user projects back to the same minute (8:00 must not show as 7:59).
    @Test func setTimeRoundTripsToTheSameMinute() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let berlin = Coordinate(latitude: 52.5, longitude: 13.367)
        let day = SolarDay.containing(utc(2026, 12, 4, 10), at: berlin)
        for (h, m) in [(8, 0), (6, 30), (12, 0), (16, 15), (23, 58)] {
            let t = try #require(day.instant(hour: h, minute: m, calendar: cal))
            let phase = try #require(day.phase(at: t))
            let back = try #require(day.time(for: phase)).roundedToMinute
            #expect(cal.component(.hour, from: back) == h && cal.component(.minute, from: back) == m)
        }
    }
}

@Suite struct OriginalTimingTests {
    static func entry(_ original: OriginalTiming) -> ImageEntry {
        ImageEntry(source: .file(name: "x"), phase: .noon, original: original)
    }

    static let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// Positions on macOS' own sun path are found again at their instants.
    @Test func positionsOnTheMacOSPathMatchTheirTimes() throws {
        let day = SolarDay.containing(utc(2026, 6, 21, 12), at: munich)
        let times = [-9.0, -5.5, -2.0, 0.25, 3.0, 7.0].map { day.noon.addingTimeInterval($0 * 3_600) }
        let model = MacOSSun.coordinate(at: day.noon, timeZone: Self.berlin)
        let entries = times.map { t -> ImageEntry in
            let p = SolarCalculator.position(at: t, coordinate: model)
            return Self.entry(.sun(altitude: p.altitude, azimuth: p.azimuth))
        }
        let moments = OriginalTiming.moments(for: entries, on: day, timeZone: Self.berlin)
        for (entry, t) in zip(entries, times) {
            let m = try #require(moments[entry.id])
            #expect(abs(m.time.timeIntervalSince(t)) < 5)
            #expect(m.miss < 0.01)
        }
    }

    /// Higher than macOS' December sun ever gets (≈ 67.7° at noon): shown around noon, missed.
    @Test func unreachablePositionReportsTheMiss() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let noon = Self.entry(.sun(altitude: 85, azimuth: 200))
        let night = Self.entry(.sun(altitude: -40, azimuth: 300))
        let m = try #require(OriginalTiming.moments(for: [noon, night], on: day, timeZone: Self.berlin)[noon.id])
        let modelNoon = SolarCalculator.instant(ofHourAngle: 0, near: day.noon, longitude: 15)
        #expect(abs(m.time.timeIntervalSince(modelNoon)) < 120)
        #expect(m.miss > OriginalTiming.reachedWithin)
    }

    /// Of two afternoon images at the same altitude, macOS always takes the first.
    @Test func tiedImageIsNotShown() {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let first = Self.entry(.sun(altitude: 20, azimuth: 250))
        let second = Self.entry(.sun(altitude: 20, azimuth: 200))
        let morning = Self.entry(.sun(altitude: 20, azimuth: 100))
        let moments = OriginalTiming.moments(for: [first, second, morning], on: day, timeZone: Self.berlin)
        #expect(moments[first.id] != nil && moments[morning.id] != nil)
        #expect(moments[second.id] == nil)
    }

    @Test func clockTimeIsWallClock() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let day = SolarDay.containing(utc(2026, 12, 4, 10), at: Coordinate(latitude: 52.5, longitude: 13.367))
        let e = Self.entry(.clock(secondsOfDay: 6.5 * 3_600 + 30))
        let m = try #require(OriginalTiming.moments(for: [e], on: day, calendar: cal)[e.id])
        #expect(cal.dateComponents([.hour, .minute, .second], from: m.time) == DateComponents(hour: 6, minute: 30, second: 30))
    }
}

@Suite struct MacOSSunTests {
    static let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// Equator on the meridian of the UTC offset: 15° E in winter, 30° E in summer.
    @Test func meridianFollowsTheUTCOffset() {
        #expect(MacOSSun.coordinate(at: utc(2026, 12, 5, 12), timeZone: Self.berlin) == Coordinate(latitude: 0, longitude: 15))
        #expect(MacOSSun.coordinate(at: utc(2026, 7, 5, 12), timeZone: Self.berlin) == Coordinate(latitude: 0, longitude: 30))
    }

    /// Probe samples measured on two Macs (PLAN §13 R6): within the probe's resolution plus
    /// the small offset seen in every sample (≤ 0.5°).
    @Test func matchesTheProbeSamples() {
        let samples: [(Date, Double)] = [
            (utc(2026, 12, 4, 17, 19), -6.2), (utc(2026, 12, 4, 17, 27), -8.2),
            (utc(2026, 12, 5, 8, 41), 51.5), (utc(2026, 12, 5, 9, 25), 60.0),
        ]
        for (t, altitude) in samples {
            #expect(abs(MacOSSun.position(at: t, timeZone: Self.berlin).altitude - altitude) < 0.8)
        }
    }

    /// With a location, macOS computes the real sun there.
    @Test func locationModelUsesTheLocation() {
        let t = utc(2026, 12, 5, 11)
        #expect(MacOSSun.coordinate(at: t, model: .location(munich), timeZone: Self.berlin) == munich)
        #expect(MacOSSun.position(at: t, model: .location(munich), timeZone: Self.berlin)
                == SolarCalculator.position(at: t, coordinate: munich))
    }

    @Test func settingResolvesTheModel() {
        #expect(MacOSSun.Setting.automatic.model(location: munich, locationServicesEnabled: true) == .location(munich))
        #expect(MacOSSun.Setting.automatic.model(location: munich, locationServicesEnabled: false) == .timeZoneMeridian)
        #expect(MacOSSun.Setting.withLocation.model(location: munich, locationServicesEnabled: false) == .location(munich))
        #expect(MacOSSun.Setting.withoutLocation.model(location: munich, locationServicesEnabled: true) == .timeZoneMeridian)
    }

    /// A settings file without the setting decodes as automatic.
    @Test func missingSettingDecodesAsAutomatic() throws {
        let data = try JSONEncoder().encode(AppSettings())
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "macOSSunStored")
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.macOSSun == .automatic)
    }

    @Test func picksNearestAltitudeInTheSameHalf() {
        let positions = [
            SunPosition(altitude: 30, azimuth: 120),   // morning, nearest overall
            SunPosition(altitude: 20, azimuth: 240),   // afternoon
            SunPosition(altitude: 45, azimuth: 200),   // afternoon
            SunPosition(altitude: 20, azimuth: 260),   // afternoon, tied with [1]
        ]
        #expect(MacOSSun.select(positions, sun: SunPosition(altitude: 29, azimuth: 250)) == 1)
        #expect(MacOSSun.select(positions, sun: SunPosition(altitude: 40, azimuth: 250)) == 2)
        #expect(MacOSSun.select(positions, sun: SunPosition(altitude: -10, azimuth: 100)) == 0)
    }
}
