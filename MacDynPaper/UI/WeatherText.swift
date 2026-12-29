import MacDynPaperKit
import SwiftUI

/// Texts about the weather, also used by the iOS app.
@MainActor
enum WeatherText {
    static func name(_ source: WeatherSource) -> String {
        switch source {
        case .off: String(localized: "Off")
        case .brightSky: "Bright Sky (DWD)"
        case .openMeteo: "Open-Meteo"
        case .metNorway: "MET Norway"
        }
    }

    static func name(_ model: OpenMeteoModel) -> LocalizedStringKey {
        switch model {
        case .bestMatch: "Automatic"
        case .iconD2: "DWD ICON-D2 (2 km, Germany)"
        case .iconEU: "DWD ICON-EU (7 km, Europe)"
        case .meteoFrance: "Météo-France AROME"
        case .ecmwf: "ECMWF IFS (25 km, worldwide)"
        }
    }

    static func description(_ source: WeatherSource) -> LocalizedStringKey? {
        switch source {
        case .off: nil
        case .brightSky: "Measurements and forecasts of the Deutscher Wetterdienst, through Bright Sky. Germany only."
        case .openMeteo: "Weather models and satellite measurements of the sunlight, through Open-Meteo. Free for non-commercial use."
        case .metNorway: "The forecast of the Norwegian Meteorological Institute, worldwide. Without measurements."
        }
    }

    static func attribution(_ source: WeatherSource) -> (LocalizedStringKey, URL)? {
        switch source {
        case .off: nil
        case .brightSky: ("Source: Deutscher Wetterdienst, via brightsky.dev", URL(string: "https://brightsky.dev")!)
        case .openMeteo: ("Weather data by Open-Meteo.com", URL(string: "https://open-meteo.com")!)
        case .metNorway: ("Data from MET Norway", URL(string: "https://api.met.no")!)
        }
    }

    /// "+14 min", "−12 min", "±0 min".
    static func minutes(_ seconds: TimeInterval) -> String {
        offset(Int((seconds / 60).rounded()))
    }

    static func offset(_ minutes: Int) -> String {
        let sign = minutes > 0 ? "+" : minutes < 0 ? "−" : "±"
        return String(localized: "\(sign)\(abs(minutes)) min")
    }

    /// "4.0×".
    static func factor(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + "×"
    }

    static func clouds(_ s: SkySample) -> String {
        func percent(_ x: Double?) -> String { x.map { "\(Int(($0 * 100).rounded())) %" } ?? "–" }
        if s.lowClouds != nil || s.midClouds != nil || s.highClouds != nil {
            return String(localized: "Clouds low \(percent(s.lowClouds)), middle \(percent(s.midClouds)), high \(percent(s.highClouds))")
        }
        return String(localized: "Clouds \(percent(s.cloudCover))")
    }
}
