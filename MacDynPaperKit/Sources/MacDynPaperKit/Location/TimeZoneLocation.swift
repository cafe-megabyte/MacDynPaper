import Foundation

/// Reference coordinates of a time zone's principal city, from the system's `zone.tab`
/// (PLAN §11, last fallback).
public enum TimeZoneLocation {
    public static let tablePath = "/usr/share/zoneinfo/zone.tab"

    public static func coordinate(for identifier: String = TimeZone.current.identifier) -> Coordinate? {
        guard let table = try? String(contentsOfFile: tablePath, encoding: .utf8) else { return nil }
        return coordinate(for: identifier, in: table)
    }

    /// Looks `identifier` up in the text of a `zone.tab` (iOS brings its own copy).
    public static func coordinate(for identifier: String, in table: String) -> Coordinate? {
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let columns = line.split(separator: "\t")
            guard columns.count >= 3, columns[2] == identifier else { continue }
            return parse(String(columns[1]))
        }
        return nil
    }

    /// Parses ISO 6709 `±DDMM±DDDMM` or `±DDMMSS±DDDMMSS`.
    static func parse(_ s: String) -> Coordinate? {
        guard let split = s.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        let lat = String(s[s.startIndex ..< split]), lon = String(s[split...])
        guard let latitude = component(lat, degreeDigits: 2), let longitude = component(lon, degreeDigits: 3) else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    private static func component(_ s: String, degreeDigits: Int) -> Double? {
        let sign: Double = s.hasPrefix("-") ? -1 : 1
        let digits = Array(s.dropFirst())
        guard digits.count == degreeDigits + 2 || digits.count == degreeDigits + 4,
              let d = Double(String(digits[0 ..< degreeDigits])),
              let m = Double(String(digits[degreeDigits ..< degreeDigits + 2])) else { return nil }
        var value = d + m / 60
        if digits.count == degreeDigits + 4, let sec = Double(String(digits[(degreeDigits + 2)...])) { value += sec / 3_600 }
        return sign * value
    }
}
