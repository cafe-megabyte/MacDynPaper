import Foundation
import MacDynPaperKit
import Observation

/// Fetches the weather for the weather correction and keeps it current (PLAN §17).
///
/// Around sunrise and sunset, where the weather moves the times, it loads every 15 minutes
/// (MET Norway: 30), otherwise once the sun gets near the horizon again, at the latest after 3 hours.
@MainActor
@Observable
final class WeatherService {
    private(set) var report: WeatherReport?
    /// Darkening from `report`, kept so views do not rebuild it.
    private(set) var dimming: SkyDimming?
    private(set) var lastError: String?
    private(set) var isLoading = false

    private(set) var stations: [WeatherStation] = []
    private(set) var isLoadingStations = false
    private(set) var stationsError: String?

    /// Called after every load that changed the report.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var reportSettings: WeatherSettings?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var stationsPlace: Coordinate?

    /// Older data is no longer used.
    static let maximumAge: TimeInterval = 12 * 3_600

    /// The darkening to apply for `settings` at `coordinate`, `nil` when off or out of date.
    func dimming(for settings: WeatherSettings, at coordinate: Coordinate?, now: Date = Date()) -> SkyDimming? {
        guard settings.source != .off, let report, let coordinate, reportSettings == settings,
              report.coordinate.distance(to: WeatherClient.rounded(coordinate)) < 5,
              now.timeIntervalSince(report.fetched) < Self.maximumAge else { return nil }
        return dimming
    }

    /// Loads the weather if it is due, or always with `force`, and arms the next load.
    func refresh(_ settings: WeatherSettings, at coordinate: Coordinate?, force: Bool = false) {
        timer?.invalidate()
        timer = nil
        guard settings.source != .off, let coordinate else {
            task?.cancel()
            task = nil
            let changed = report != nil
            report = nil
            dimming = nil
            reportSettings = nil
            lastError = nil
            isLoading = false
            if changed { onChange?() }
            return
        }
        let interval = Self.interval(for: settings.source)
        if !force {
            // Already on its way.
            if task != nil { return }
            if let report, reportSettings == settings,
               report.coordinate.distance(to: WeatherClient.rounded(coordinate)) < 2,
               Date().timeIntervalSince(report.fetched) < interval - 60 {
                schedule(settings, at: coordinate, from: report.fetched)
                return
            }
        }
        task?.cancel()
        isLoading = true
        task = Task { [weak self] in
            let result: Result<WeatherReport, Error>
            do { result = .success(try await WeatherClient.fetch(settings, at: coordinate)) } catch { result = .failure(error) }
            guard let self, !Task.isCancelled else { return }
            isLoading = false
            task = nil
            switch result {
            case .success(let report):
                self.report = report
                self.dimming = report.dimming
                reportSettings = settings
                lastError = nil
                onChange?()
            case .failure(let error):
                lastError = (error as? WeatherError)?.description ?? error.localizedDescription
                // Old data stays in use until it is too old.
                if let report, Date().timeIntervalSince(report.fetched) >= Self.maximumAge {
                    self.report = nil
                    dimming = nil
                    onChange?()
                }
            }
            schedule(settings, at: coordinate, from: Date())
        }
    }

    /// Bright Sky stations near `coordinate` that measure clouds or radiation (loaded once per place).
    func loadStations(near coordinate: Coordinate?) {
        guard let coordinate, !isLoadingStations else { return }
        if let stationsPlace, stationsPlace.distance(to: coordinate) < 5, stationsError == nil, !stations.isEmpty { return }
        isLoadingStations = true
        stationsError = nil
        Task {
            do {
                stations = try await BrightSky.stations(near: coordinate)
                stationsPlace = coordinate
            } catch {
                stationsError = (error as? WeatherError)?.description ?? error.localizedDescription
            }
            isLoadingStations = false
        }
    }

    // MARK: - Schedule

    private static func interval(for source: WeatherSource) -> TimeInterval {
        source == .metNorway ? 30 * 60 : 15 * 60
    }

    private func schedule(_ settings: WeatherSettings, at coordinate: Coordinate, from last: Date) {
        let next = Self.nextLoad(after: last, interval: Self.interval(for: settings.source), at: coordinate)
        let timer = Timer(fire: max(next, Date().addingTimeInterval(60)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(settings, at: coordinate, force: true) }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Next load: after `interval` while the sun is near the horizon (−20° … +15°), otherwise
    /// when it gets there, at the latest after 3 hours.
    static func nextLoad(after last: Date, interval: TimeInterval, at coordinate: Coordinate) -> Date {
        func nearHorizon(_ t: Date) -> Bool {
            let a = SolarCalculator.position(at: t, coordinate: coordinate).altitude
            return a > -20 && a < 15
        }
        let soon = last.addingTimeInterval(interval)
        if nearHorizon(last) || nearHorizon(soon) { return soon }
        let latest = last.addingTimeInterval(3 * 3_600)
        var t = soon
        while t < latest {
            if nearHorizon(t) { return t }
            t = t.addingTimeInterval(10 * 60)
        }
        return latest
    }
}
