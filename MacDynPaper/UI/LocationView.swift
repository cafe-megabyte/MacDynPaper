import MacDynPaperKit
import MapKit
import SwiftUI

/// Location mode, status and manual selection with map and search (PLAN §11).
struct LocationView: View {
    @Environment(AppModel.self) private var model
    @State private var search = PlaceSearch()
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        Picker("Mode", selection: Binding(get: { model.settings.locationMode }, set: { model.setLocationMode($0) })) {
            Text("Automatic").tag(AppSettings.LocationMode.automatic)
            Text("Manual").tag(AppSettings.LocationMode.manual)
        }
        .pickerStyle(.segmented)

        LabeledContent("Current location") {
            VStack(alignment: .trailing) {
                Text(currentName)
                Text(sourceText).font(.caption).foregroundStyle(.secondary)
            }
        }

        if model.settings.locationMode == .automatic, model.location.isDenied || !model.location.servicesEnabled {
            HStack {
                Text("Location Services are not available to MacDynPaper.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Choose Manually") { model.setLocationMode(.manual) }
            }
        } else if model.settings.locationMode == .automatic, model.location.coordinate == nil,
                  let failure = model.location.failure {
            HStack {
                VStack(alignment: .leading) {
                    Text("Location Services could not find this Mac's location.")
                    Text(failure).font(.caption)
                }
                .foregroundStyle(.secondary)
                Spacer()
                Button("Choose Manually") { model.setLocationMode(.manual) }
            }
        }

        if model.settings.locationMode == .manual {
            Text("The images follow the sun at this place. Choose the place where this Mac is.")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextField("Search for a place", text: $search.query)
                .textFieldStyle(.roundedBorder)
            if !search.results.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(search.results) { result in
                        Button {
                            Task { await choose(result) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(result.title)
                                if !result.subtitle.isEmpty {
                                    Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 3)
                    }
                }
            }

            MapReader { proxy in
                Map(position: $camera) {
                    if let place = model.settings.manualLocation {
                        Marker(place.name, coordinate: CLLocationCoordinate2D(
                            latitude: place.coordinate.latitude, longitude: place.coordinate.longitude))
                    }
                }
                .onTapGesture { point in
                    guard let c = proxy.convert(point, from: .local) else { return }
                    Task { await place(Coordinate(latitude: c.latitude, longitude: c.longitude)) }
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onAppear(perform: centerOnManualLocation)
        }
    }

    private var currentName: String {
        guard let (c, source) = model.resolvedLocation else { return String(localized: "Unknown") }
        if source == .manual, let place = model.settings.manualLocation { return place.name }
        return String(format: "%.3f°, %.3f°", c.latitude, c.longitude)
    }

    private var sourceText: String {
        switch model.resolvedLocation?.source {
        case .manual: String(localized: "Chosen manually")
        case .automatic: String(localized: "From Location Services")
        case .lastFix: String(localized: "Last known location")
        case .timeZone: String(localized: "Estimated from the time zone \(TimeZone.current.identifier)")
        case nil: String(localized: "No location available")
        }
    }

    private func choose(_ result: PlaceSearch.Result) async {
        guard let place = await search.resolve(result) else { return }
        model.setManualLocation(place)
        search.query = ""
        centerOnManualLocation()
    }

    private func place(_ coordinate: Coordinate) async {
        let name = await PlaceSearch.name(for: coordinate)
        model.setManualLocation(Place(coordinate: coordinate, name: name))
    }

    private func centerOnManualLocation() {
        guard let place = model.settings.manualLocation else { return }
        camera = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude),
            span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8)))
    }
}
