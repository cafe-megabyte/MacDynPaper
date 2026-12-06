import Foundation

/// How macOS itself evaluates a `solar` wallpaper (PLAN §13 R1, R6), measured with `mdp probe`
/// on two Macs:
///
/// - When macOS knows the Mac's location (Location Services, answered in time), it computes the
///   **real sun at that location**. Otherwise – no location, or the location query timed out – it
///   computes the sun for **latitude 0° on the meridian of the current UTC offset** (UTC+1 → 15° E).
///   System Settings tells the two apart: "changes throughout the day, based on your location"
///   versus "changes throughout the day".
/// - Of the stored positions in the sun's current half of the day (afternoon: azimuth > 180°),
///   the one of **nearest altitude** wins; ties go to the first one.
public enum MacOSSun {
    /// Which sun macOS computes.
    public enum Model: Hashable, Sendable {
        /// macOS knows the location: the real sun there.
        case location(Coordinate)
        /// macOS has no location: latitude 0° on the meridian of the UTC offset.
        case timeZoneMeridian
    }

    /// The user's choice of model; `automatic` follows the system-wide Location Services switch.
    public enum Setting: String, Codable, CaseIterable, Sendable {
        case automatic, withLocation, withoutLocation

        /// The model for this setting, with `location` as the Mac's location.
        public func model(location: Coordinate, locationServicesEnabled: Bool) -> Model {
            switch self {
            case .withLocation: .location(location)
            case .withoutLocation: .timeZoneMeridian
            case .automatic: locationServicesEnabled ? .location(location) : .timeZoneMeridian
            }
        }
    }

    /// The place macOS computes the sun for at `date`.
    public static func coordinate(at date: Date, model: Model = .timeZoneMeridian,
                                  timeZone: TimeZone = .current) -> Coordinate {
        switch model {
        case .location(let c): c
        case .timeZoneMeridian: Coordinate(latitude: 0, longitude: Double(timeZone.secondsFromGMT(for: date)) / 240)
        }
    }

    /// The sun position macOS uses at `date`.
    public static func position(at date: Date, model: Model = .timeZoneMeridian,
                                timeZone: TimeZone = .current) -> SunPosition {
        SolarCalculator.position(at: date, coordinate: coordinate(at: date, model: model, timeZone: timeZone))
    }

    /// Afternoon half: from solar noon to solar midnight.
    public static func isAfternoon(_ p: SunPosition) -> Bool { p.azimuth > 180 }

    /// Index into `positions` of the stored position macOS picks for `sun`.
    public static func select(_ positions: [SunPosition], sun: SunPosition) -> Int? {
        let half = isAfternoon(sun)
        let sameHalf = positions.indices.filter { isAfternoon(positions[$0]) == half }
        let pool = sameHalf.isEmpty ? Array(positions.indices) : sameHalf
        // `min(by:)` returns the first of equal elements: ties go to the first position.
        return pool.min { abs(positions[$0].altitude - sun.altitude) < abs(positions[$1].altitude - sun.altitude) }
    }
}
