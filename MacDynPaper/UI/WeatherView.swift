import MacDynPaperKit
import SwiftUI

/// Weather source in the wallpaper header (PLAN §17): global, but next to the image times it moves.
struct WeatherSwitch: View {
    @Environment(AppModel.self) private var model
    @State private var showsDetails = false

    var body: some View {
        let weather = model.settings.weather
        HStack(spacing: 8) {
            Label("Weather", systemImage: "cloud.sun")
                .lineLimit(1)
                .fixedSize()
            Picker("Weather", selection: Binding(get: { weather.source }, set: { source in
                var value = model.settings.weather
                value.source = source
                model.setWeather(value)
            })) {
                Text("Off").tag(WeatherSource.off)
                ForEach(WeatherSource.allCases.filter { $0 != .off }, id: \.self) { source in
                    Text(verbatim: WeatherText.name(source)).tag(source)
                }
            }
            .labelsHidden()
            .fixedSize()
            if weather.source != .off {
                Button {
                    showsDetails = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help(Text("Weather details"))
                .accessibilityLabel(Text("Weather details"))
                .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                    WeatherDetails()
                }
                status
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
        .help(Text("With weather, the images and light and dark mode follow how bright it really is around sunrise and sunset: under thick clouds the morning images come later and the evening ones earlier. At midday the weather changes nothing. Applies to all wallpapers and to light and dark mode."))
    }

    @ViewBuilder
    private var status: some View {
        let service = model.weather
        if let error = service.lastError, model.dimming == nil {
            Label(String(localized: "Weather unavailable: \(error)"), systemImage: "exclamationmark.triangle")
        } else if service.isLoading, model.dimming == nil {
            Text("Loading weather…")
        } else if let dimming = model.dimming, let day = model.today {
            let t = AppearanceSchedule(dimming: dimming).transitions(on: day)
            let rise = t.first { $0.mode == .light }?.weatherShift ?? 0
            let set = t.first { $0.mode == .dark }?.weatherShift ?? 0
            VStack(alignment: .leading, spacing: 1) {
                Text("Morning \(WeatherText.minutes(rise)), evening \(WeatherText.minutes(set))")
                Text("Now \(WeatherText.factor(dimming.factor(at: model.now))) darker than under a clear sky")
            }
        }
    }
}

/// Source, station or model, and where the data comes from.
struct WeatherDetails: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let weather = model.settings.weather
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: WeatherText.name(weather.source)).font(.headline)
            if let description = WeatherText.description(weather.source) {
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch weather.source {
            case .brightSky: stationPicker(weather)
            case .openMeteo: modelPicker(weather)
            case .metNorway, .off: EmptyView()
            }

            Divider()
            report
            HStack {
                if let (title, url) = WeatherText.attribution(weather.source) {
                    Link(title, destination: url).font(.caption)
                }
                Spacer()
                Button("Update Now") { model.refreshWeather(force: true) }
                    .disabled(model.weather.isLoading)
            }
        }
        .padding(16)
        .frame(width: 380)
        .onAppear {
            if weather.source == .brightSky { model.weather.loadStations(near: model.resolvedLocation?.coordinate) }
        }
    }

    // MARK: - Bright Sky stations

    private func stationPicker(_ weather: WeatherSettings) -> some View {
        let service = model.weather
        var stations = service.stations
        // The chosen station stays in the list even if it is no longer among the nearest.
        if let chosen = weather.station, !stations.contains(where: { $0.id == chosen.id }) { stations.insert(chosen, at: 0) }
        return VStack(alignment: .leading, spacing: 4) {
            Picker("Station", selection: Binding(get: { weather.station?.id }, set: { id in
                var value = model.settings.weather
                value.station = stations.first { $0.id == id }
                model.setWeather(value)
            })) {
                Text("Automatic (nearest stations)").tag(String?.none)
                ForEach(stations) { station in
                    Text(verbatim: stationText(station)).tag(Optional(station.id))
                }
            }
            if service.isLoadingStations {
                Text("Looking for stations…").font(.caption).foregroundStyle(.secondary)
            } else if let error = service.stationsError {
                Text(String(localized: "Weather unavailable: \(error)")).font(.caption).foregroundStyle(.orange)
            } else if service.stations.isEmpty {
                Text("No station nearby measures clouds or sunlight.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Only stations that measure clouds or sunlight themselves. Automatic also fills gaps from other stations.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stationText(_ s: WeatherStation) -> String {
        let place = model.resolvedLocation?.coordinate
        let distance = place.map { String(format: "%.1f km", s.coordinate.distance(to: $0)) } ?? ""
        let measures = [s.measuresClouds ? String(localized: "clouds") : nil,
                        s.measuresRadiation ? String(localized: "sunlight") : nil].compactMap { $0 }.joined(separator: ", ")
        return "\(s.name) – \(distance), \(Int(s.height)) m · \(measures)"
    }

    // MARK: - Open-Meteo models

    private func modelPicker(_ weather: WeatherSettings) -> some View {
        Picker("Model", selection: Binding(get: { weather.openMeteoModel }, set: { m in
            var value = model.settings.weather
            value.openMeteoModel = m
            model.setWeather(value)
        })) {
            ForEach(OpenMeteoModel.allCases, id: \.self) { m in
                Text(WeatherText.name(m)).tag(m)
            }
        }
    }

    // MARK: - Report

    @ViewBuilder
    private var report: some View {
        let service = model.weather
        VStack(alignment: .leading, spacing: 3) {
            if let report = service.report {
                Text("Updated \(report.fetched.formatted(date: .omitted, time: .shortened))")
                if let s = report.cloudStation {
                    Text("Clouds from \(s.name), \(String(format: "%.1f", s.distance)) km away, \(Int(s.height)) m high")
                }
                if let sample = report.cloudSample(near: model.now) {
                    Text(WeatherText.clouds(sample))
                }
            }
            if service.isLoading {
                Text("Loading weather…")
            } else if let error = service.lastError {
                Text(String(localized: "Weather unavailable: \(error)")).foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
