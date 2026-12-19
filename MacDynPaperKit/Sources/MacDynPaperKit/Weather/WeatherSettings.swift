import Foundation

/// Where the weather comes from (PLAN §17).
public enum WeatherSource: String, Codable, CaseIterable, Sendable {
    /// Sun only, as without weather.
    case off
    /// DWD station observations and MOSMIX point forecasts through brightsky.dev (Germany).
    case brightSky
    /// Weather models through open-meteo.com, with satellite radiation.
    case openMeteo
    /// The forecast of the Norwegian Meteorological Institute (api.met.no).
    case metNorway
}

/// Weather model asked from Open-Meteo.
public enum OpenMeteoModel: String, Codable, CaseIterable, Sendable {
    /// Open-Meteo picks the best model for the place.
    case bestMatch = "best_match"
    /// DWD ICON-D2, about 2 km, Germany and neighbors.
    case iconD2 = "icon_d2"
    /// DWD ICON-EU, about 7 km, Europe.
    case iconEU = "icon_eu"
    /// Météo-France AROME and ARPEGE.
    case meteoFrance = "meteofrance_seamless"
    /// ECMWF IFS, about 25 km, worldwide.
    case ecmwf = "ecmwf_ifs025"
}

/// A DWD station that Bright Sky serves current observations for.
public struct WeatherStation: Codable, Hashable, Sendable, Identifiable {
    public var dwdID: String?
    public var wmoID: String?
    public var name: String
    public var coordinate: Coordinate
    /// Meters above sea level.
    public var height: Double
    public var measuresClouds: Bool
    public var measuresRadiation: Bool
    public var measuresVisibility: Bool

    public var id: String { dwdID.map { "dwd:\($0)" } ?? "wmo:\(wmoID ?? name)" }

    public init(dwdID: String?, wmoID: String?, name: String, coordinate: Coordinate, height: Double,
                measuresClouds: Bool = false, measuresRadiation: Bool = false, measuresVisibility: Bool = false) {
        self.dwdID = dwdID
        self.wmoID = wmoID
        self.name = name
        self.coordinate = coordinate
        self.height = height
        self.measuresClouds = measuresClouds
        self.measuresRadiation = measuresRadiation
        self.measuresVisibility = measuresVisibility
    }
}

public struct WeatherSettings: Codable, Hashable, Sendable {
    public var source: WeatherSource
    /// Bright Sky: the station to use; `nil` = the nearest ones (Bright Sky fills gaps from others).
    public var station: WeatherStation?
    public var openMeteoModel: OpenMeteoModel

    public init(source: WeatherSource = .off, station: WeatherStation? = nil, openMeteoModel: OpenMeteoModel = .bestMatch) {
        self.source = source
        self.station = station
        self.openMeteoModel = openMeteoModel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = (try? c.decode(WeatherSource.self, forKey: .source)) ?? .off
        station = try? c.decode(WeatherStation.self, forKey: .station)
        openMeteoModel = (try? c.decode(OpenMeteoModel.self, forKey: .openMeteoModel)) ?? .bestMatch
    }
}
