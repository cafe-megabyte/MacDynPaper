import Foundation

/// A geographic coordinate in degrees. Latitude is positive north, longitude positive east.
public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in kilometers.
    public func distance(to other: Coordinate) -> Double {
        let lat1 = latitude.radians, lat2 = other.latitude.radians
        let dLat = lat2 - lat1, dLon = (other.longitude - longitude).radians
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6371.0 * asin(min(1, sqrt(h)))
    }
}

/// Geometric (refraction-free) sun position in degrees.
/// Azimuth is measured clockwise from north (0 = N, 90 = E, 180 = S, 270 = W).
public struct SunPosition: Hashable, Sendable {
    public var altitude: Double
    public var azimuth: Double

    public init(altitude: Double, azimuth: Double) {
        self.altitude = altitude
        self.azimuth = azimuth
    }

    /// Great-circle angle to another sky position, in degrees.
    public func angle(to other: SunPosition) -> Double {
        let a1 = altitude.radians, a2 = other.altitude.radians
        let c = sin(a1) * sin(a2) + cos(a1) * cos(a2) * cos((azimuth - other.azimuth).radians)
        return acos(min(max(c, -1), 1)).degrees
    }
}

/// NOAA solar position algorithm (Meeus, low precision). Pure Swift, no refraction.
///
/// Accuracy is about 0.01° in declination and a few seconds in time for years 1900–2100,
/// which is far better than the wallpaper needs.
public enum SolarCalculator {

    /// Declination (degrees) and equation of time (minutes) at the given instant.
    public static func declinationAndEquationOfTime(at date: Date) -> (declination: Double, equationOfTime: Double) {
        let jd = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (jd - 2_451_545.0) / 36_525.0

        let l0 = (280.46646 + t * (36_000.76983 + 0.0003032 * t)).normalizedDegrees
        let m = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)

        let c = sin(m.radians) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin((2 * m).radians) * (0.019993 - 0.000101 * t)
            + sin((3 * m).radians) * 0.000289
        let trueLongitude = l0 + c
        let omega = 125.04 - 1_934.136 * t
        let lambda = trueLongitude - 0.00569 - 0.00478 * sin(omega.radians)

        let eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let eps = eps0 + 0.00256 * cos(omega.radians)

        let declination = asin(sin(eps.radians) * sin(lambda.radians)).degrees

        let y = pow(tan((eps / 2).radians), 2)
        let l0r = l0.radians, mr = m.radians
        let eot = 4 * (y * sin(2 * l0r)
            - 2 * e * sin(mr)
            + 4 * e * y * sin(mr) * cos(2 * l0r)
            - 0.5 * y * y * sin(4 * l0r)
            - 1.25 * e * e * sin(2 * mr)).degrees
        return (declination, eot)
    }

    /// Hour angle in degrees, in −180 ..< 180. Zero at solar noon, ±180 at solar midnight,
    /// negative before noon.
    public static func hourAngle(at date: Date, longitude: Double) -> Double {
        let (_, eot) = declinationAndEquationOfTime(at: date)
        let utcMinutes = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) / 60
        let trueSolarMinutes = (utcMinutes + eot + 4 * longitude).truncatingRemainder(dividingBy: 1_440)
        var h = (trueSolarMinutes < 0 ? trueSolarMinutes + 1_440 : trueSolarMinutes) / 4 - 180
        if h >= 180 { h -= 360 }
        return h
    }

    /// Geometric sun position at the given instant and place.
    public static func position(at date: Date, coordinate: Coordinate) -> SunPosition {
        let (declination, _) = declinationAndEquationOfTime(at: date)
        let h = hourAngle(at: date, longitude: coordinate.longitude)
        return position(latitude: coordinate.latitude, declination: declination, hourAngle: h)
    }

    /// Sun position from latitude, declination and hour angle (all degrees).
    public static func position(latitude: Double, declination: Double, hourAngle: Double) -> SunPosition {
        let phi = latitude.radians, dec = declination.radians, h = hourAngle.radians
        let sinAlt = sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(h)
        let altitude = asin(max(-1, min(1, sinAlt))).degrees
        let azimuth = (atan2(sin(h), cos(h) * sin(phi) - tan(dec) * cos(phi)).degrees + 180).normalizedDegrees
        return SunPosition(altitude: altitude, azimuth: azimuth)
    }

    /// The instant near `date` (within ±12 h) at which the hour angle equals `target`.
    /// Uses fixed-point iteration; converges in 2–3 steps because the equation of time
    /// changes by less than 30 s per day.
    public static func instant(ofHourAngle target: Double, near date: Date, longitude: Double) -> Date {
        var t = date
        for _ in 0 ..< 5 {
            var delta = target - hourAngle(at: t, longitude: longitude)
            delta = (delta + 540).truncatingRemainder(dividingBy: 360) - 180   // wrap to −180 ..< 180
            if abs(delta) < 1e-6 { break }
            t = t.addingTimeInterval(delta / 15 * 3_600)   // 15° of hour angle per hour
        }
        return t
    }
}

extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
    var normalizedDegrees: Double {
        let r = truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
}
