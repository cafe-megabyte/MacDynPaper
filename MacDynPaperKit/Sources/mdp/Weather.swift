import Foundation
import MacDynPaperKit

/// `mdp weather`: fetch the weather and show how it moves sunrise, sunset and the light/dark
/// switches (PLAN §17).
enum WeatherCommand {
    static func run(source: WeatherSource, settings base: WeatherSettings, coordinate c: Coordinate, date: Date,
                    listStations: Bool) async {
        if listStations {
            do {
                let stations = try await BrightSky.stations(near: c)
                print("stations near \(String(format: "%.2f, %.2f", c.latitude, c.longitude)) that measure clouds or radiation:")
                for s in stations {
                    let what = [s.measuresClouds ? "clouds" : nil, s.measuresRadiation ? "radiation" : nil,
                                s.measuresVisibility ? "visibility" : nil].compactMap { $0 }.joined(separator: ", ")
                    print("  " + s.name.padding(toLength: 28, withPad: " ", startingAt: 0) + String(format: "%5.1f km %5.0f m  dwd %@ wmo %@  %@",
                                 s.coordinate.distance(to: c), s.height, (s.dwdID ?? "-") as NSString,
                                 (s.wmoID ?? "-") as NSString, what as NSString))
                }
            } catch {
                print("stations: \(error)")
            }
            return
        }
        var settings = base
        settings.source = source
        let report: WeatherReport
        do {
            report = try await WeatherClient.fetch(settings, at: c, now: date)
        } catch {
            print("weather: \(error)")
            return
        }
        let dimming = report.dimming
        let observed = report.samples.filter(\.observed).count
        print("source \(source.rawValue): \(report.samples.count) samples, \(observed) observed")
        if let s = report.cloudStation {
            print("clouds from \(s.name), \(String(format: "%.1f", s.distance)) km, \(Int(s.height)) m")
        }
        let day = SolarDay.containing(date, at: c)
        let hm = DateFormatter()
        hm.dateFormat = "HH:mm"
        print("\nlocal  sun°   darker  shift°  felt°")
        var t = day.start
        while t <= day.end {
            let alt = SolarCalculator.position(at: t, coordinate: c).altitude
            if alt > -20 {
                print(String(format: "%@  %5.1f   %5.1f×   %4.1f   %5.1f", hm.string(from: t) as NSString, alt,
                             dimming.factor(at: t), dimming.shift(at: t), dimming.effectiveAltitude(alt, at: t)))
            }
            t = t.addingTimeInterval(30 * 60)
        }
        let clear = AppearanceSchedule().transitions(on: day)
        let felt = AppearanceSchedule(dimming: dimming).transitions(on: day)
        print("")
        for (a, b) in zip(clear, felt) {
            let label = a.mode == .light ? "sunrise / light mode" : "sunset / dark mode "
            print("\(label): \(hm.string(from: a.date)) → \(hm.string(from: b.date))  (weather \(String(format: "%+.0f", b.weatherShift / 60)) min)")
        }
    }
}
