import CoreLocation
import MacDynPaperKit
import MapKit
import SwiftUI

/// Where the images follow the sun: from Location Services, or chosen on the map (PLAN §11).
struct LocationScreen: View {
    @Environment(PhoneModel.self) private var model
    @State private var search = PlaceSearch()
    @State private var camera: MapCameraPosition = .automatic
    @FocusState private var isSearching: Bool

    var body: some View {
        List {
            Section {
                Picker("Location", selection: Binding { model.appSettings.locationMode } set: { model.setLocationMode($0) }) {
                    Text("Automatic").tag(AppSettings.LocationMode.automatic)
                    Text("Manual").tag(AppSettings.LocationMode.manual)
                }
                .pickerStyle(.segmented)
                LabeledContent("Current location") {
                    VStack(alignment: .trailing) {
                        LocationText()
                        Text(sourceText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                if model.appSettings.locationMode == .automatic {
                    Text("The images follow the sun at this place. The app looks for the place when it is open.")
                }
            }

            if model.appSettings.locationMode == .automatic {
                if model.location.isDenied {
                    Section {
                        Text("iDynPaper may not use your location.")
                        if let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url) }
                    }
                } else if model.location.coordinate == nil, let failure = model.location.failure {
                    Section { Text(failure).foregroundStyle(.secondary) }
                }
            } else {
                manual
            }
        }
        .navigationTitle("Location")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var manual: some View {
        Section {
            TextField("Search for a place", text: $search.query).autocorrectionDisabled().focused($isSearching)
            ForEach(search.results) { result in
                Button {
                    Task { await choose(result) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(result.title)
                        if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .foregroundStyle(.primary)
            }
            MapReader { proxy in
                Map(position: $camera) {
                    if let place = model.appSettings.manualLocation {
                        Marker(place.name, coordinate: CLLocationCoordinate2D(place.coordinate))
                    }
                }
                .onTapGesture { point in
                    guard let c = proxy.convert(point, from: .local) else { return }
                    let coordinate = Coordinate(latitude: c.latitude, longitude: c.longitude)
                    Task { model.setManualLocation(Place(coordinate: coordinate, name: await PlaceSearch.name(for: coordinate))) }
                }
            }
            .frame(height: 300)
            .listRowInsets(EdgeInsets())
            .onAppear(perform: center)
        } footer: {
            Text("Search, or tap the place on the map.")
        }
    }

    private var sourceText: String {
        switch model.resolvedLocation.source {
        case .manual: String(localized: "Chosen manually")
        case .automatic: String(localized: "From Location Services")
        case .lastFix: String(localized: "Last known location")
        case .timeZone: String(localized: "Estimated from the time zone \(TimeZone.current.identifier)")
        }
    }

    private func choose(_ result: PlaceSearch.Result) async {
        guard let place = await search.resolve(result) else { return }
        model.setManualLocation(place)
        search.query = ""
        isSearching = false
        center()
    }

    private func center() {
        camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(model.resolvedLocation.coordinate),
                                            span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8)))
    }
}

private extension CLLocationCoordinate2D {
    init(_ c: Coordinate) { self.init(latitude: c.latitude, longitude: c.longitude) }
}

/// The name of the place, or its coordinates.
struct LocationText: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let (c, source) = model.resolvedLocation
        if source == .manual, let place = model.appSettings.manualLocation {
            Text(place.name)
        } else if source == .timeZone {
            Text("Estimated")
        } else {
            Text(verbatim: String(format: "%.2f°, %.2f°", c.latitude, c.longitude))
        }
    }
}
