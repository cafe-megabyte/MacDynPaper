import CoreLocation
import MacDynPaperKit
import Observation

/// Automatic location via CoreLocation with reduced accuracy (PLAN §11).
@MainActor
@Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored var onFix: ((Coordinate) -> Void)?

    private(set) var coordinate: Coordinate?
    private(set) var authorization: CLAuthorizationStatus
    private(set) var isRunning = false
    /// Why the last request found no location; cleared by the next fix.
    private(set) var failure: String?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    var isDenied: Bool { authorization == .denied || authorization == .restricted }
    var servicesEnabled: Bool { CLLocationManager.locationServicesEnabled() }

    func start() {
        isRunning = true
        switch authorization {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.startMonitoringSignificantLocationChanges()
            manager.requestLocation()
        default:
            break
        }
    }

    func stop() {
        isRunning = false
        manager.stopMonitoringSignificantLocationChanges()
    }

    // Delegate callbacks arrive on the main thread because the manager was created there.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            authorization = status
            if isRunning { start() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let c = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        MainActor.assumeIsolated {
            coordinate = c
            failure = nil
            onFix?(c)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        MainActor.assumeIsolated { failure = message }
    }
}
