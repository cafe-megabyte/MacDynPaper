import MacDynPaperKit
import MapKit
import Observation

/// Place search for the manual location (PLAN §11). Queries go to Apple only.
@MainActor
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    struct Result: Identifiable, Hashable {
        let id = UUID()
        let title: String
        let subtitle: String
    }

    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    @ObservationIgnored private var completions: [UUID: MKLocalSearchCompletion] = [:]

    private(set) var results: [Result] = []

    var query = "" {
        didSet {
            if query.isEmpty { results = [] }
            completer.queryFragment = query
        }
    }

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func resolve(_ result: Result) async -> Place? {
        guard let completion = completions[result.id] else { return nil }
        let response = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
        guard let item = response?.mapItems.first else { return nil }
        let c = item.location.coordinate
        return Place(coordinate: Coordinate(latitude: c.latitude, longitude: c.longitude), name: result.title)
    }

    /// A display name for a tapped map point.
    static func name(for coordinate: Coordinate) async -> String {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if let request = MKReverseGeocodingRequest(location: location),
           let item = try? await request.mapItems.first,
           let name = item.addressRepresentations?.cityWithContext ?? item.name {
            return name
        }
        return String(format: "%.3f°, %.3f°", coordinate.latitude, coordinate.longitude)
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            completions = [:]
            // Read from our own (main-actor) completer instead of sending the parameter.
            results = self.completer.results.prefix(8).map { completion in
                let r = Result(title: completion.title, subtitle: completion.subtitle)
                completions[r.id] = completion
                return r
            }
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}
}
