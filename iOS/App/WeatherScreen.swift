import MacDynPaperKit
import SwiftUI

/// Where the weather comes from, and what it does to the times (PLAN §17).
struct WeatherScreen: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let weather = model.appSettings.weather
        List {
            Section {
                Picker("Weather", selection: Binding { weather.source } set: { source in change { $0.source = source } }) {
                    ForEach(WeatherSource.allCases, id: \.self) { Text(verbatim: WeatherText.name($0)).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("With weather, the images follow how bright it really is around sunrise and sunset: under thick clouds the morning images come later and the evening ones earlier. At midday the weather changes nothing.")
            }

            if weather.source != .off {
                Section {
                    switch weather.source {
                    case .brightSky: stationPicker(weather)
                    case .openMeteo: modelPicker(weather)
                    case .metNorway, .off: EmptyView()
                    }
                    report
                    Button("Update Now") { model.refreshWeather(force: true) }.disabled(model.weather.isLoading)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let description = WeatherText.description(weather.source) { Text(description) }
                        if let (title, url) = WeatherText.attribution(weather.source) { Link(title, destination: url).font(.footnote) }
                        Text("The app loads the weather when it is open, and in the background when iOS allows it. Without a network it uses the last forecast, for up to a day and a half.")
                    }
                }
            }
        }
        .navigationTitle("Weather")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: weather.source) {
            if weather.source == .brightSky { model.weather.loadStations(near: model.resolvedLocation.coordinate) }
        }
    }

    private func change(_ change: (inout WeatherSettings) -> Void) {
        var value = model.appSettings.weather
        change(&value)
        model.setWeather(value)
    }

    @ViewBuilder
    private func stationPicker(_ weather: WeatherSettings) -> some View {
        let service = model.weather
        // The chosen station stays in the list even if it is no longer among the nearest.
        let chosen = weather.station.flatMap { chosen in service.stations.contains { $0.id == chosen.id } ? nil : chosen }
        let stations = (chosen.map { [$0] } ?? []) + service.stations
        Picker("Station", selection: Binding { weather.station?.id } set: { id in change { $0.station = stations.first { $0.id == id } } }) {
            Text("Automatic (nearest stations)").tag(String?.none)
            ForEach(stations) { station in
                Text(verbatim: "\(station.name), \(distance(station))").tag(Optional(station.id))
            }
        }
        .pickerStyle(.navigationLink)
        if service.isLoadingStations {
            Text("Looking for stations…").foregroundStyle(.secondary)
        } else if let error = service.stationsError {
            Text("Weather unavailable: \(error)").foregroundStyle(.orange)
        }
    }

    private func distance(_ station: WeatherStation) -> String {
        String(format: "%.0f km", station.coordinate.distance(to: model.resolvedLocation.coordinate))
    }

    private func modelPicker(_ weather: WeatherSettings) -> some View {
        Picker("Model", selection: Binding { weather.openMeteoModel } set: { new in change { $0.openMeteoModel = new } }) {
            ForEach(OpenMeteoModel.allCases, id: \.self) { Text(WeatherText.name($0)).tag($0) }
        }
        .pickerStyle(.navigationLink)
    }

    @ViewBuilder
    private var report: some View {
        let service = model.weather
        LabeledContent("Today") { WeatherSummary(day: model.today(at: Date())) }
        if let date = model.weatherDate {
            LabeledContent("Updated") { Text(date, format: .dateTime.day().month().hour().minute()) }
        }
        if let dimming = model.dimming {
            Text("Now \(WeatherText.factor(dimming.factor(at: Date()))) darker than under a clear sky").foregroundStyle(.secondary)
        }
        if let report = service.report {
            if let station = report.cloudStation {
                Text("Clouds from \(station.name), \(station.distance.formatted(.number.precision(.fractionLength(1)))) km away, \(Int(station.height)) m high")
                    .foregroundStyle(.secondary)
            }
            if let sample = report.cloudSample(near: Date()) { Text(WeatherText.clouds(sample)).foregroundStyle(.secondary) }
        }
        if let error = service.lastError {
            if model.dimming == nil {
                Text("Weather unavailable: \(error)").foregroundStyle(.orange)
            } else {
                Text("No new weather, the last forecast is in use: \(error)").foregroundStyle(.secondary)
            }
        }
    }
}

/// How much the weather moves sunrise and sunset today, or why it does not.
struct WeatherSummary: View {
    @Environment(PhoneModel.self) private var model
    let day: SolarDay

    var body: some View {
        if model.appSettings.weather.source == .off {
            Text("Off")
        } else if let dimming = model.dimming {
            let sunrise = SolarPhase(half: .rising, level: 0), sunset = SolarPhase(half: .setting, level: 0)
            Text("Morning \(shift(sunrise, dimming)), evening \(shift(sunset, dimming))")
        } else if model.weather.isLoading {
            Text("Loading weather…")
        } else {
            Text("No data")
        }
    }

    private func shift(_ phase: SolarPhase, _ dimming: SkyDimming) -> String {
        guard let clear = day.time(for: phase), let cloudy = day.time(for: phase, dimming: dimming) else { return "–" }
        return WeatherText.minutes(cloudy.timeIntervalSince(clear))
    }
}
