import Foundation
import Testing
@testable import MacDynPaperKit

/// Overcast all day at Munich on 4 Dec 2026, one sample per hour.
private func overcast(observed: Bool = false, cover: Double = 1) -> [SkySample] {
    (0 ..< 48).map { SkySample(date: utc(2026, 12, 4) .addingTimeInterval(Double($0) * 3_600), observed: observed, cloudCover: cover) }
}

@Suite struct SkyDimmingTests {
    @Test func clearSkyChangesNothing() {
        let dimming = SkyDimming(coordinate: munich, samples: overcast(cover: 0))
        let t = utc(2026, 12, 4, 7)
        #expect(dimming.factor(at: t) == 1)
        #expect(dimming.effectiveAltitude(-2, at: t) == -2)
    }

    @Test func overcastIsFourTimesDarkerByCloudsAlone() {
        let dimming = SkyDimming(coordinate: munich, samples: overcast())
        let t = utc(2026, 12, 4, 7)
        #expect(abs(dimming.factor(at: t) - 4) < 0.01)
        #expect(abs(dimming.shift(at: t) - log(4) / log(2.2)) < 0.01)
        // Full around the horizon, none at noon in winter or deep in the night.
        #expect(abs(dimming.effectiveAltitude(0, at: t) + dimming.shift(at: t)) < 1e-9)
        #expect(dimming.effectiveAltitude(18, at: t) == 18)
        #expect(dimming.effectiveAltitude(-30, at: t) == -30)
    }

    @Test func feltAltitudeStaysMonotonic() {
        let dimming = SkyDimming(coordinate: munich, samples: overcast().map {
            var s = $0; s.fog = 1; s.precipitation = 10; return s
        })
        let t = utc(2026, 12, 4, 7)
        // Overcast 4×, fog 2×, heavy rain 1.5×.
        #expect(abs(dimming.shift(at: t) - log(12) / log(2.2)) < 1e-9)
        var last = -Double.infinity
        for a in stride(from: -40.0, through: 40, by: 0.25) {
            let felt = dimming.effectiveAltitude(a, at: t)
            #expect(felt > last)
            last = felt
        }
    }

    @Test func highCloudsDarkenLittle() {
        let high = SkySample(date: utc(2026, 12, 4, 7), observed: false, lowClouds: 0, midClouds: 0, highClouds: 1)
        let low = SkySample(date: utc(2026, 12, 4, 7), observed: false, lowClouds: 1, midClouds: 0, highClouds: 0)
        #expect(SkyDimming.cloudFactor(for: high)! < 1.05)
        #expect(abs(SkyDimming.cloudFactor(for: low)! - 4) < 0.01)
    }

    @Test func radiationWinsWhereTheSunIsHigh() {
        // Noon: clear sky about 280 W/m²; 70 W/m² is four times darker, although no clouds are reported.
        let noon = utc(2026, 12, 4, 11, 15)
        let clear = SkyDimming.clearSkyRadiation(from: noon, to: noon, at: munich)
        let samples = [
            SkySample(date: noon, observed: false, cloudCover: 0),
            SkySample(date: noon, observed: false, radiation: clear / 4),
        ]
        #expect(abs(SkyDimming(coordinate: munich, samples: samples).factor(at: noon) - 4) < 0.05)
    }

    @Test func lastObservationCorrectsTheForecastAndFades() {
        let noon = utc(2026, 12, 4, 11)
        let clear = SkyDimming.clearSkyRadiation(from: noon, to: noon, at: munich)
        var samples = overcast(cover: 0)
        samples.append(SkySample(date: noon, observed: true, radiation: clear / 8))
        let dimming = SkyDimming(coordinate: munich, samples: samples)
        #expect(abs(dimming.factor(at: noon) - 8) < 0.1)
        let later = dimming.factor(at: noon.addingTimeInterval(90 * 60))
        #expect(later > 1.5 && later < 3)
        #expect(dimming.factor(at: noon.addingTimeInterval(8 * 3_600)) < 1.02)
    }

    @Test func overcastMovesTheSwitches() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let clear = AppearanceSchedule().transitions(on: day)
        let felt = AppearanceSchedule(dimming: SkyDimming(coordinate: munich, samples: overcast())).transitions(on: day)
        try #require(clear.count == 2 && felt.count == 2)
        let later = felt[0].date.timeIntervalSince(clear[0].date) / 60
        let earlier = clear[1].date.timeIntervalSince(felt[1].date) / 60
        // About 1.8° of sun at about 8°/h in Munich in December.
        #expect(later > 8 && later < 20)
        #expect(earlier > 8 && earlier < 20)
        #expect(abs(felt[0].weatherShift / 60 - later) < 0.01)
        #expect(felt[0].base == clear[0].base)
    }

    @Test func projectionMovesTwilightImagesOnly() throws {
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        var project = WallpaperProject(name: "t")
        let noon = ImageEntry(source: .file(name: "noon"), phase: .noon)
        let dawn = ImageEntry(source: .file(name: "dawn"), phase: SolarPhase(half: .rising, level: -3))
        project.entries = [noon, dawn]
        let dimming = SkyDimming(coordinate: munich, samples: overcast())
        let result = try #require(Projector.project(project, on: day, dimming: dimming))
        #expect(result.item(for: noon.id)?.weatherShift == 0)
        #expect((result.item(for: dawn.id)?.weatherShift ?? 0) > 8 * 60)
    }

    @Test func settingsDecodeWithoutWeather() throws {
        let data = Data(#"{"locationMode":"automatic","hasLaunchedBefore":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(settings.weather.source == .off)
    }
}

@Suite struct WeatherParsingTests {
    let place = Coordinate(latitude: 48.4, longitude: 9.99)

    @Test func brightSky() throws {
        let weather = Data(#"""
        {"weather":[
          {"timestamp":"2026-12-19T06:00:00+00:00","source_id":6260,"cloud_cover":100,"solar":0.0,"visibility":7300,"condition":"dry","precipitation":0.0},
          {"timestamp":"2026-12-19T09:00:00+00:00","source_id":5317,"cloud_cover":97,"solar":0.047,"visibility":2700,"condition":"fog","precipitation":0.0}],
         "sources":[
          {"id":6260,"observation_type":"current","station_name":"ULM-MAEHRINGEN","distance":7597,"height":593,"lat":48.44,"lon":9.92,"dwd_station_id":"15444","wmo_station_id":"10840"},
          {"id":5317,"observation_type":"forecast","station_name":"ULM-MAEHRINGEN","distance":7597,"height":593,"lat":48.44,"lon":9.92,"dwd_station_id":"15444","wmo_station_id":"10840"}]}
        """#.utf8)
        let current = Data(#"""
        {"weather":{"timestamp":"2026-12-19T06:30:00+00:00","source_id":1,"cloud_cover":100,"solar_30":0.0,"visibility":7720,"condition":"dry","precipitation_60":0.0,"fallback_source_ids":{"cloud_cover":2}},
         "sources":[{"id":1,"observation_type":"synop","station_name":"Ulm-Westend","lat":48.40,"lon":9.99,"height":480},
                    {"id":2,"observation_type":"synop","station_name":"Ulm-Maehringen","lat":48.4418,"lon":9.92161,"height":592.6}]}
        """#.utf8)
        let report = try BrightSky.parse(weather: weather, current: current, place: place, now: utc(2026, 12, 19, 7))
        #expect(report.samples.count == 3)
        #expect(report.samples.filter(\.observed).count == 2)
        let forecast = try #require(report.samples.first { !$0.observed })
        #expect(forecast.fog == 1 && forecast.radiation == 47 && forecast.radiationPeriod == 3_600)
        #expect(report.cloudStation?.name == "Ulm-Maehringen")
        #expect(abs((report.cloudStation?.distance ?? 0) - 6.9) < 0.3)
    }

    @Test func openMeteoSkipsSatelliteHoursNotYetMeasured() throws {
        let t0 = utc(2026, 12, 19, 7).timeIntervalSince1970
        let forecast = Data("""
        {"hourly":{"time":[\(t0),\(t0 + 3600)],"cloud_cover":[100,90],"cloud_cover_low":[100,null],"cloud_cover_mid":[100,80],
          "cloud_cover_high":[60,0],"visibility":[null,null],"precipitation":[0,0.2]},
         "minutely_15":{"time":[\(t0),\(t0 + 900)],"shortwave_radiation_instant":[0,4]}}
        """.utf8)
        let satellite = Data("""
        {"hourly":{"time":[\(t0),\(t0 + 3600)],"shortwave_radiation":[0,14]}}
        """.utf8)
        let report = try OpenMeteo.parse(forecast: forecast, satellite: satellite, place: place, now: utc(2026, 12, 19, 7, 30))
        #expect(report.samples.filter(\.observed).count == 1)
        #expect(report.samples.filter { $0.radiation != nil && !$0.observed }.count == 2)
        #expect(report.samples.first { $0.lowClouds == 1 }?.highClouds == 0.6)
    }

    @Test func openMeteoWithoutCloudsHasNoData() {
        let forecast = Data(#"{"hourly":{"time":[1797660000],"cloud_cover":[null]}}"#.utf8)
        #expect(throws: WeatherError.noData) {
            try OpenMeteo.parse(forecast: forecast, satellite: nil, place: place, now: Date())
        }
    }

    @Test func metNorway() throws {
        let data = Data(#"""
        {"properties":{"timeseries":[
          {"time":"2026-12-19T07:00:00Z","data":{"instant":{"details":{"cloud_area_fraction":97.7,"cloud_area_fraction_low":0.8,
            "cloud_area_fraction_medium":95.3,"cloud_area_fraction_high":93.0,"fog_area_fraction":0.0}},
            "next_1_hours":{"details":{"precipitation_amount":0.1}}}}]}}
        """#.utf8)
        let report = try METNorway.parse(data, place: place, now: Date())
        let s = try #require(report.samples.first)
        #expect(s.date == utc(2026, 12, 19, 7))
        #expect(abs((s.midClouds ?? 0) - 0.953) < 1e-9 && s.precipitation == 0.1 && s.fog == 0)
    }
}

/// When the iOS app asks for background time.
@Suite struct WeatherScheduleTests {
    let berlin = Coordinate(latitude: 52.52, longitude: 13.4)
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// All loads of a day if iOS granted each at once.
    private func loads(on day: String) throws -> [Double] {
        let start = calendar.startOfDay(for: try Date(day + "T10:00:00Z", strategy: .iso8601))
        let end = start.addingTimeInterval(24 * 3_600)
        var hours: [Double] = [], time = start
        while true {
            time = WeatherSchedule.next(after: time, at: berlin, calendar: calendar)
            guard time < end else { return hours }
            hours.append(time.timeIntervalSince(start) / 3_600)
        }
    }

    @Test func asksOnlyWhenTheWeatherMatters() throws {
        for (day, night, noon) in [("2026-12-29", 0.0 ..< 4.5, nil), ("2026-03-20", 0.0 ..< 2.5, 9.0 ..< 14.0),
                                   ("2026-06-21", nil, 7.0 ..< 17.0)] as [(String, Range<Double>?, Range<Double>?)] {
            let hours = try loads(on: day)
            print(day, hours.map { ($0 * 10).rounded() / 10 })
            #expect((6 ... 14).contains(hours.count), "\(day): \(hours)")
            for quiet in [night, noon].compactMap({ $0 }) { #expect(!hours.contains { quiet.contains($0) }, "\(day): \(hours)") }
            // For a night without network.
            #expect(hours.contains { $0 >= 20 && $0 < 21 }, "\(day): \(hours)")
            #expect(zip(hours, hours.dropFirst()).allSatisfy { $1 - $0 > 0.99 })
        }
    }

    /// Loaded in the evening, then offline: the morning still follows the clouds.
    @Test func eveningForecastLastsThroughAnOfflineNight() throws {
        let evening = try Date("2026-12-29T19:00:00Z", strategy: .iso8601)
        let samples = (0 ..< 36).map { SkySample(date: evening.addingTimeInterval(Double($0) * 3_600), observed: false, cloudCover: 1) }
        let weather = PosterWeather(settings: WeatherSettings(source: .brightSky),
                                    report: WeatherReport(source: .brightSky, coordinate: berlin, fetched: evening, samples: samples))
        var settings = PosterSettings(coordinate: berlin, defaultWallpaperID: UUID())
        settings.weather = weather.settings
        for hours in [12.5, 21.5] {
            let time = evening.addingTimeInterval(hours * 3_600)
            let dimming = try #require(weather.dimming(for: settings, now: time))
            #expect(dimming.shift(at: time) > 1)
        }
    }
}
