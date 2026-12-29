import Foundation

/// Weather fetched from one source for one place (PLAN §17).
public struct WeatherReport: Codable, Hashable, Sendable {
    /// Where a measured value came from (Bright Sky).
    public struct Station: Codable, Hashable, Sendable {
        public var name: String
        /// Kilometers from the place.
        public var distance: Double
        /// Meters above sea level.
        public var height: Double
    }

    public var source: WeatherSource
    /// The place asked for (rounded, see ``WeatherClient/rounded(_:)``).
    public var coordinate: Coordinate
    public var fetched: Date
    public var samples: [SkySample]
    /// The station the latest cloud observation came from.
    public var cloudStation: Station?

    public var dimming: SkyDimming { SkyDimming(coordinate: coordinate, samples: samples) }

    /// The latest sample at or before `date` with cloud data, else the first after it.
    public func cloudSample(near date: Date) -> SkySample? {
        let withClouds = samples.filter { $0.cloudCover != nil || $0.lowClouds != nil }
        return withClouds.last { $0.date <= date } ?? withClouds.first
    }
}

public enum WeatherError: Error, CustomStringConvertible, Equatable {
    case http(status: Int, reason: String?)
    case noData

    public var description: String {
        switch self {
        case .http(let status, let reason): "HTTP \(status)" + (reason.map { ": \($0)" } ?? "")
        case .noData: "no weather data for this place"
        }
    }
}

/// Fetches the weather from the chosen source.
public enum WeatherClient {
    /// Places are sent rounded to 0.01° (about 1 km): enough for weather, and no more precise
    /// than needed.
    public static func rounded(_ c: Coordinate) -> Coordinate {
        Coordinate(latitude: (c.latitude * 100).rounded() / 100, longitude: (c.longitude * 100).rounded() / 100)
    }

    public static func fetch(_ settings: WeatherSettings, at coordinate: Coordinate, now: Date = Date(),
                             session: URLSession = .shared) async throws -> WeatherReport {
        let place = rounded(coordinate)
        switch settings.source {
        case .off:
            return WeatherReport(source: .off, coordinate: place, fetched: now, samples: [])
        case .brightSky:
            return try await BrightSky.fetch(at: place, station: settings.station, now: now, session: session)
        case .openMeteo:
            return try await OpenMeteo.fetch(at: place, model: settings.openMeteoModel, now: now, session: session)
        case .metNorway:
            return try await METNorway.fetch(at: place, now: now, session: session)
        }
    }

    static func get(_ url: URL, session: URLSession, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        var (data, response) = try await session.data(for: request)
        var status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Gateways of these free services fail now and then: one more try.
        if [502, 503, 504].contains(status) {
            try await Task.sleep(for: .seconds(2))
            (data, response) = try await session.data(for: request)
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        guard status == 200 else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let reason = (json?["detail"] ?? json?["reason"]) as? String
            throw WeatherError.http(status: status, reason: reason)
        }
        return data
    }

    static func url(_ base: String, _ items: [(String, String)]) -> URL {
        var components = URLComponents(string: base)!
        components.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components.url!
    }

    static func coordinateItems(_ c: Coordinate, lat: String = "lat", lon: String = "lon") -> [(String, String)] {
        [(lat, String(format: "%.2f", c.latitude)), (lon, String(format: "%.2f", c.longitude))]
    }

    static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        #if os(iOS)
        return "iDynPaper/\(version) (iOS dynamic wallpaper app)"
        #else
        return "MacDynPaper/\(version) (macOS dynamic wallpaper app)"
        #endif
    }
}

// MARK: - Bright Sky (DWD)

/// brightsky.dev: DWD observations and MOSMIX forecasts. Data: Deutscher Wetterdienst.
public enum BrightSky {
    static let base = "https://api.brightsky.dev"

    static func fetch(at place: Coordinate, station: WeatherStation?, now: Date, session: URLSession) async throws -> WeatherReport {
        let selector: [(String, String)]
        if let station {
            selector = station.dwdID.map { [("dwd_station_id", $0)] } ?? [("wmo_station_id", station.wmoID ?? "")]
        } else {
            selector = WeatherClient.coordinateItems(place)
        }
        let iso = ISO8601DateFormatter()
        let weatherURL = WeatherClient.url("\(base)/weather", selector + [
            ("date", iso.string(from: now.addingTimeInterval(-12 * 3_600))),
            ("last_date", iso.string(from: now.addingTimeInterval(36 * 3_600))),
        ])
        let currentURL = WeatherClient.url("\(base)/current_weather", selector)
        async let weather = WeatherClient.get(weatherURL, session: session)
        // Current observations are optional: a forecast point alone still helps.
        async let current = try? WeatherClient.get(currentURL, session: session)
        return try parse(weather: await weather, current: await current, place: place, now: now)
    }

    struct Source: Decodable {
        var id: Int
        var observation_type: String
        var station_name: String?
        var distance: Double?
        var height: Double?
        var lat: Double
        var lon: Double
        var dwd_station_id: String?
        var wmo_station_id: String?
    }

    struct Record: Decodable {
        var timestamp: String
        var source_id: Int?
        var cloud_cover: Double?
        var solar: Double?
        var solar_30: Double?
        var visibility: Double?
        var condition: String?
        var precipitation: Double?
        var precipitation_60: Double?
        var fallback_source_ids: [String: Int]?
    }

    struct WeatherResponse: Decodable { var weather: [Record]; var sources: [Source] }
    struct CurrentResponse: Decodable { var weather: Record; var sources: [Source] }

    static func parse(weather: Data, current: Data?, place: Coordinate, now: Date) throws -> WeatherReport {
        let decoder = JSONDecoder()
        let response = try decoder.decode(WeatherResponse.self, from: weather)
        let iso = ISO8601DateFormatter()
        var sources = Dictionary(response.sources.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var samples: [SkySample] = response.weather.compactMap { r in
            guard let date = iso.date(from: r.timestamp) else { return nil }
            let observed = r.source_id.flatMap { sources[$0] }.map { $0.observation_type != "forecast" } ?? false
            // `solar`: kWh/m² in the hour before the timestamp.
            return sample(r, date: date, observed: observed, radiation: r.solar.map { $0 * 1_000 }, period: 3_600,
                          precipitation: r.precipitation)
        }

        var cloudStation: WeatherReport.Station?
        if let current, let c = try? decoder.decode(CurrentResponse.self, from: current),
           let date = iso.date(from: c.weather.timestamp) {
            for s in c.sources { sources[s.id] = s }
            // `solar_30`: kWh/m² in the 30 minutes before the timestamp.
            samples.append(sample(c.weather, date: date, observed: true, radiation: c.weather.solar_30.map { $0 * 2_000 },
                                  period: 1_800, precipitation: c.weather.precipitation_60))
            if c.weather.cloud_cover != nil,
               let id = c.weather.fallback_source_ids?["cloud_cover"] ?? c.weather.source_id, let s = sources[id] {
                cloudStation = station(s, place: place)
            }
        }
        if cloudStation == nil,
           let r = response.weather.last(where: { $0.cloud_cover != nil && (iso.date(from: $0.timestamp) ?? .distantFuture) <= now }),
           let id = r.fallback_source_ids?["cloud_cover"] ?? r.source_id, let s = sources[id] {
            cloudStation = station(s, place: place)
        }
        guard !samples.isEmpty else { throw WeatherError.noData }
        return WeatherReport(source: .brightSky, coordinate: place, fetched: now, samples: samples, cloudStation: cloudStation)
    }

    private static func sample(_ r: Record, date: Date, observed: Bool, radiation: Double?, period: TimeInterval,
                               precipitation: Double?) -> SkySample {
        SkySample(date: date, observed: observed, cloudCover: r.cloud_cover.map { $0 / 100 },
                  fog: r.condition == "fog" ? 1 : nil, visibility: r.visibility, precipitation: precipitation,
                  radiation: radiation, radiationPeriod: period)
    }

    private static func station(_ s: Source, place: Coordinate) -> WeatherReport.Station {
        WeatherReport.Station(name: displayName(s.station_name ?? "?"),
                              distance: place.distance(to: Coordinate(latitude: s.lat, longitude: s.lon)),
                              height: s.height ?? 0)
    }

    /// "ULM-MAEHRINGEN" → "Ulm-Maehringen".
    static func displayName(_ name: String) -> String {
        name == name.uppercased() ? name.capitalized : name
    }

    /// Stations near `place` that report current clouds or radiation themselves, nearest first.
    /// Asks each of the `limit` nearest observing stations what it measures.
    public static func stations(near place: Coordinate, limit: Int = 12, session: URLSession = .shared) async throws -> [WeatherStation] {
        let place = WeatherClient.rounded(place)
        let url = WeatherClient.url("\(base)/sources", WeatherClient.coordinateItems(place) + [("max_dist", "50000")])
        struct Sources: Decodable { var sources: [Source] }
        let all = try JSONDecoder().decode(Sources.self, from: try await WeatherClient.get(url, session: session)).sources
        var nearest: [String: WeatherStation] = [:]
        for s in all where s.observation_type == "synop" || s.observation_type == "current" {
            guard s.dwd_station_id != nil || s.wmo_station_id != nil else { continue }
            let station = WeatherStation(dwdID: s.dwd_station_id, wmoID: s.wmo_station_id,
                                         name: displayName(s.station_name ?? "?"),
                                         coordinate: Coordinate(latitude: s.lat, longitude: s.lon), height: s.height ?? 0)
            if let known = nearest[station.id],
               known.coordinate.distance(to: place) <= station.coordinate.distance(to: place) { continue }
            nearest[station.id] = station
        }
        let candidates = nearest.values.sorted { $0.coordinate.distance(to: place) < $1.coordinate.distance(to: place) }.prefix(limit)
        return await withTaskGroup(of: WeatherStation?.self) { group in
            for candidate in candidates {
                group.addTask { try? await probe(candidate, session: session) }
            }
            var result: [WeatherStation] = []
            for await station in group {
                if let station, station.measuresClouds || station.measuresRadiation { result.append(station) }
            }
            return result.sorted { $0.coordinate.distance(to: place) < $1.coordinate.distance(to: place) }
        }
    }

    /// What `station` measures itself (asked by station, Bright Sky fills nothing in).
    private static func probe(_ station: WeatherStation, session: URLSession) async throws -> WeatherStation {
        let selector = station.dwdID.map { [("dwd_station_id", $0)] } ?? [("wmo_station_id", station.wmoID ?? "")]
        let data = try await WeatherClient.get(WeatherClient.url("\(base)/current_weather", selector), session: session)
        let r = try JSONDecoder().decode(CurrentResponse.self, from: data).weather
        var result = station
        result.measuresClouds = r.cloud_cover != nil
        result.measuresRadiation = r.solar_30 != nil
        result.measuresVisibility = r.visibility != nil
        return result
    }
}

// MARK: - Open-Meteo

/// open-meteo.com: model forecasts and satellite radiation. Weather data by Open-Meteo.com (CC BY 4.0).
public enum OpenMeteo {
    static func fetch(at place: Coordinate, model: OpenMeteoModel, now: Date, session: URLSession) async throws -> WeatherReport {
        let coordinate = WeatherClient.coordinateItems(place, lat: "latitude", lon: "longitude")
        let forecastURL = WeatherClient.url("https://api.open-meteo.com/v1/forecast", coordinate + [
            ("models", model.rawValue),
            ("hourly", "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high,visibility,precipitation"),
            ("minutely_15", "shortwave_radiation_instant"),
            ("past_days", "1"), ("forecast_days", "2"), ("timeformat", "unixtime"),
        ])
        let satelliteURL = WeatherClient.url("https://satellite-api.open-meteo.com/v1/archive", coordinate + [
            ("hourly", "shortwave_radiation"), ("past_days", "1"), ("forecast_days", "1"), ("timeformat", "unixtime"),
        ])
        async let forecast = WeatherClient.get(forecastURL, session: session)
        // The satellite only adds measurements; the forecast alone is enough.
        async let satellite = try? WeatherClient.get(satelliteURL, session: session)
        return try parse(forecast: await forecast, satellite: await satellite, place: place, now: now)
    }

    struct Series: Decodable {
        var time: [Double]
        var cloud_cover: [Double?]?
        var cloud_cover_low: [Double?]?
        var cloud_cover_mid: [Double?]?
        var cloud_cover_high: [Double?]?
        var visibility: [Double?]?
        var precipitation: [Double?]?
        var shortwave_radiation: [Double?]?
        var shortwave_radiation_instant: [Double?]?
    }

    struct Response: Decodable { var hourly: Series?; var minutely_15: Series? }

    static func parse(forecast: Data, satellite: Data?, place: Coordinate, now: Date) throws -> WeatherReport {
        let decoder = JSONDecoder()
        let response = try decoder.decode(Response.self, from: forecast)
        var samples: [SkySample] = []
        func at(_ values: [Double?]?, _ i: Int) -> Double? {
            guard let values, i < values.count else { return nil }
            return values[i]
        }
        if let h = response.hourly {
            for (i, t) in h.time.enumerated() {
                let sample = SkySample(date: Date(timeIntervalSince1970: t), observed: false,
                                       cloudCover: at(h.cloud_cover, i).map { $0 / 100 },
                                       lowClouds: at(h.cloud_cover_low, i).map { $0 / 100 },
                                       midClouds: at(h.cloud_cover_mid, i).map { $0 / 100 },
                                       highClouds: at(h.cloud_cover_high, i).map { $0 / 100 },
                                       visibility: at(h.visibility, i), precipitation: at(h.precipitation, i))
                if sample.cloudCover != nil || sample.lowClouds != nil { samples.append(sample) }
            }
        }
        if let m = response.minutely_15 {
            for (i, t) in m.time.enumerated() {
                guard let radiation = at(m.shortwave_radiation_instant, i) else { continue }
                samples.append(SkySample(date: Date(timeIntervalSince1970: t), observed: false, radiation: radiation))
            }
        }
        // Satellite: mean of the hour before each time. Later hours are filled from models: skip them.
        if let satellite, let s = try? decoder.decode(Response.self, from: satellite).hourly {
            for (i, t) in s.time.enumerated() {
                let date = Date(timeIntervalSince1970: t)
                guard date <= now, let radiation = at(s.shortwave_radiation, i) else { continue }
                samples.append(SkySample(date: date, observed: true, radiation: radiation, radiationPeriod: 3_600))
            }
        }
        guard samples.contains(where: { $0.cloudCover != nil || $0.lowClouds != nil }) else { throw WeatherError.noData }
        return WeatherReport(source: .openMeteo, coordinate: place, fetched: now, samples: samples)
    }
}

// MARK: - MET Norway

/// api.met.no Locationforecast. Data from MET Norway (CC BY 4.0).
public enum METNorway {
    static func fetch(at place: Coordinate, now: Date, session: URLSession) async throws -> WeatherReport {
        let url = WeatherClient.url("https://api.met.no/weatherapi/locationforecast/2.0/complete",
                                    WeatherClient.coordinateItems(place))
        // MET Norway asks every client to identify itself.
        let data = try await WeatherClient.get(url, session: session, headers: ["User-Agent": WeatherClient.userAgent])
        return try parse(data, place: place, now: now)
    }

    struct Response: Decodable {
        struct Properties: Decodable { var timeseries: [Entry] }
        struct Entry: Decodable {
            var time: String
            var data: Values
        }
        struct Values: Decodable {
            struct Instant: Decodable { var details: Details }
            struct Next: Decodable { var details: Details? }
            var instant: Instant
            var next_1_hours: Next?
        }
        struct Details: Decodable {
            var cloud_area_fraction: Double?
            var cloud_area_fraction_low: Double?
            var cloud_area_fraction_medium: Double?
            var cloud_area_fraction_high: Double?
            var fog_area_fraction: Double?
            var precipitation_amount: Double?
        }
        var properties: Properties
    }

    static func parse(_ data: Data, place: Coordinate, now: Date) throws -> WeatherReport {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let iso = ISO8601DateFormatter()
        let samples: [SkySample] = response.properties.timeseries.compactMap { entry in
            guard let date = iso.date(from: entry.time) else { return nil }
            let d = entry.data.instant.details
            return SkySample(date: date, observed: false, cloudCover: d.cloud_area_fraction.map { $0 / 100 },
                             lowClouds: d.cloud_area_fraction_low.map { $0 / 100 },
                             midClouds: d.cloud_area_fraction_medium.map { $0 / 100 },
                             highClouds: d.cloud_area_fraction_high.map { $0 / 100 },
                             fog: d.fog_area_fraction.map { $0 / 100 },
                             precipitation: entry.data.next_1_hours?.details?.precipitation_amount)
        }
        guard !samples.isEmpty else { throw WeatherError.noData }
        return WeatherReport(source: .metNorway, coordinate: place, fetched: now, samples: samples)
    }
}
