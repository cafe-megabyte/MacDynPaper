import Foundation

/// Light/dark appearance indices (`ap` in `solar`/`h24`, the whole dictionary in `apr`).
public struct Appearance: Hashable, Sendable {
    public var light: Int
    public var dark: Int

    public init(light: Int, dark: Int) {
        self.light = light
        self.dark = dark
    }

    init?(plist: Any?) {
        guard let dict = plist as? [String: Any],
              let l = (dict["l"] as? NSNumber)?.intValue,
              let d = (dict["d"] as? NSNumber)?.intValue else { return nil }
        self.init(light: l, dark: d)
    }

    var plist: [String: Any] { ["l": light, "d": dark] }
}

public struct SolarPoint: Hashable, Sendable {
    public var position: SunPosition
    public var index: Int

    public init(altitude: Double, azimuth: Double, index: Int) {
        self.position = SunPosition(altitude: altitude, azimuth: azimuth)
        self.index = index
    }
}

public struct TimePoint: Hashable, Sendable {
    /// Fraction of the day, 0 ..< 1.
    public var time: Double
    public var index: Int
}

/// Dynamic-desktop metadata stored in the XMP namespace `apple_desktop` (PLAN §2).
public enum DesktopMetadata: Hashable, Sendable {
    case solar(appearance: Appearance?, points: [SolarPoint])
    case h24(appearance: Appearance?, points: [TimePoint])
    case apr(Appearance)

    public static let namespace = "http://ns.apple.com/namespace/1.0/"
    public static let prefix = "apple_desktop"

    public enum Kind: String, CaseIterable, Sendable { case solar, h24, apr }

    public var kind: Kind {
        switch self {
        case .solar: .solar
        case .h24: .h24
        case .apr: .apr
        }
    }

    public enum DecodingError: Error { case invalidBase64, invalidPlist, missingFields }

    /// Decodes the base64 attribute value of the given kind.
    public static func decode(kind: Kind, base64: String) throws -> DesktopMetadata {
        guard let data = Data(base64Encoded: base64.filter { !$0.isWhitespace }) else { throw DecodingError.invalidBase64 }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            throw DecodingError.invalidPlist
        }
        switch kind {
        case .apr:
            guard let ap = Appearance(plist: plist) else { throw DecodingError.missingFields }
            return .apr(ap)
        case .solar:
            guard let dict = plist as? [String: Any], let si = dict["si"] as? [[String: Any]] else {
                throw DecodingError.missingFields
            }
            let points = try si.map { item -> SolarPoint in
                guard let a = (item["a"] as? NSNumber)?.doubleValue,
                      let z = (item["z"] as? NSNumber)?.doubleValue,
                      let i = (item["i"] as? NSNumber)?.intValue else { throw DecodingError.missingFields }
                return SolarPoint(altitude: a, azimuth: z, index: i)
            }
            return .solar(appearance: Appearance(plist: dict["ap"]), points: points)
        case .h24:
            guard let dict = plist as? [String: Any], let ti = dict["ti"] as? [[String: Any]] else {
                throw DecodingError.missingFields
            }
            let points = try ti.map { item -> TimePoint in
                guard let t = (item["t"] as? NSNumber)?.doubleValue,
                      let i = (item["i"] as? NSNumber)?.intValue else { throw DecodingError.missingFields }
                return TimePoint(time: t, index: i)
            }
            return .h24(appearance: Appearance(plist: dict["ap"]), points: points)
        }
    }

    /// Binary-plist encoding of `solar` metadata, base64 encoded, as stored in the XMP attribute.
    public static func encodeSolar(appearance: Appearance?, points: [SolarPoint]) -> String {
        var dict: [String: Any] = [
            "si": points.map { ["a": $0.position.altitude, "z": $0.position.azimuth, "i": $0.index] as [String: Any] },
        ]
        if let appearance { dict["ap"] = appearance.plist }
        // Encoding a dictionary of plist types cannot fail.
        let data = try! PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        return data.base64EncodedString()
    }

    /// Extracts the first `apple_desktop` metadata found in an XMP packet.
    /// Prefers `solar`, then `h24`, then `apr`.
    public static func parse(xmp: String) -> DesktopMetadata? {
        for kind in [Kind.solar, .h24, .apr] {
            if let value = XMPPacket.value(of: kind.rawValue, in: xmp),
               let metadata = try? decode(kind: kind, base64: value) {
                return metadata
            }
        }
        return nil
    }
}

/// Minimal text-level access to `apple_desktop:*` values in an XMP packet. Handles both the
/// attribute form (`apple_desktop:solar="…"`) and the element form
/// (`<apple_desktop:solar>…</apple_desktop:solar>`).
public enum XMPPacket {
    /// Range of the value (without quotes or tags).
    public static func valueRange(of name: String, in xmp: String) -> Range<String.Index>? {
        let qualified = "\(DesktopMetadata.prefix):\(name)"
        if let attr = xmp.range(of: "\(qualified)=\"") {
            if let close = xmp.range(of: "\"", range: attr.upperBound ..< xmp.endIndex) {
                return attr.upperBound ..< close.lowerBound
            }
        }
        if let attr = xmp.range(of: "\(qualified)='") {
            if let close = xmp.range(of: "'", range: attr.upperBound ..< xmp.endIndex) {
                return attr.upperBound ..< close.lowerBound
            }
        }
        if let open = xmp.range(of: "<\(qualified)>"),
           let close = xmp.range(of: "</\(qualified)>", range: open.upperBound ..< xmp.endIndex) {
            return open.upperBound ..< close.lowerBound
        }
        return nil
    }

    public static func value(of name: String, in xmp: String) -> String? {
        valueRange(of: name, in: xmp).map { String(xmp[$0]) }
    }
}
