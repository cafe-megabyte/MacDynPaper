import Foundation

/// Converts desktop metadata into phases (PLAN §6.2).
public enum Importer {
    public enum ImportError: Error, CustomStringConvertible {
        case noDynamicMetadata
        case indexOutOfRange(Int, count: Int)
        case tooFewImages

        public var description: String {
            switch self {
            case .noDynamicMetadata: "the file contains no dynamic-wallpaper metadata"
            case .indexOutOfRange(let i, let n): "metadata references image \(i), but the file has \(n) images"
            case .tooFewImages: "the file has fewer than two images"
            }
        }
    }

    public struct Phased: Sendable {
        public var index: Int
        public var phase: SolarPhase
        public var original: OriginalTiming? = nil
    }

    public struct Result: Sendable {
        public var kind: DesktopMetadata.Kind
        public var items: [Phased]
        public var appearance: Appearance?
        /// Set for `solar` imports.
        public var fit: SunPathFit?
        /// `true` when the metadata does not describe a real sun path and the fallback was used.
        public var usedFallback: Bool
    }

    /// The name a wallpaper gets when `file` is imported.
    public static func name(for file: URL) -> String {
        if ProjectBundle.isBundle(file), let bundle = try? ProjectBundle(url: file) { return bundle.importName }
        return file.deletingPathExtension().lastPathComponent
    }

    /// The files whose ``name(for:)`` is already taken, by an existing wallpaper or by an earlier
    /// file in the list. Like file names in the Finder, names are compared ignoring case.
    public static func filesWithTakenNames(_ files: [URL], existing: [String]) -> [URL] {
        var taken = Set(existing.map { $0.lowercased() })
        return files.filter { !taken.insert(name(for: $0).lowercased()).inserted }
    }

    public static func phases(for metadata: DesktopMetadata, imageCount: Int) throws -> Result {
        let result: Result
        switch metadata {
        case let .solar(appearance, points):
            result = solar(points: points, appearance: appearance)
        case let .h24(appearance, points):
            result = h24(points: points, appearance: appearance)
        case let .apr(appearance):
            result = Result(kind: .apr,
                            items: [Phased(index: appearance.light, phase: .noon),
                                    Phased(index: appearance.dark, phase: .midnight)],
                            appearance: appearance, fit: nil, usedFallback: false)
        }
        for item in result.items where item.index < 0 || item.index >= imageCount {
            throw ImportError.indexOutOfRange(item.index, count: imageCount)
        }
        guard result.items.count >= 2 else { throw ImportError.tooFewImages }
        return result
    }

    static func solar(points: [SolarPoint], appearance: Appearance?) -> Result {
        let positions = points.map(\.position)
        if let fit = SunPathFit(points: positions), fit.isAcceptable,
           let mapper = PhaseMapper(minimum: fit.minimumAltitude, maximum: fit.maximumAltitude) {
            let items = zip(points, fit.hourAngles).map { point, h in
                Phased(index: point.index,
                       phase: SolarPhase(half: h < 0 ? .rising : .setting,
                                         level: mapper.level(forAltitude: point.position.altitude)),
                       original: .sun(altitude: point.position.altitude, azimuth: point.position.azimuth))
            }
            return Result(kind: .solar, items: items, appearance: appearance, fit: fit, usedFallback: false)
        }

        // Fallback for hand-made metadata: highest image = noon, extremes = anchors.
        let fit = SunPathFit(points: positions)
        guard let noon = points.max(by: { $0.position.altitude < $1.position.altitude }),
              let low = points.min(by: { $0.position.altitude < $1.position.altitude }) else {
            return Result(kind: .solar, items: [], appearance: appearance, fit: fit, usedFallback: true)
        }
        let mapper = PhaseMapper(minimum: low.position.altitude, maximum: noon.position.altitude)
        // Sun moves clockwise in azimuth when noon is to the south, counter-clockwise when north.
        let noonIsNorth = cos(noon.position.azimuth.radians) > 0
        let items = points.map { p -> Phased in
            var diff = (p.position.azimuth - noon.position.azimuth + 540).truncatingRemainder(dividingBy: 360) - 180
            if noonIsNorth { diff = -diff }
            let level = mapper?.level(forAltitude: p.position.altitude) ?? 0
            return Phased(index: p.index, phase: SolarPhase(half: diff < 0 ? .rising : .setting, level: level),
                          original: .sun(altitude: p.position.altitude, azimuth: p.position.azimuth))
        }
        return Result(kind: .solar, items: items, appearance: appearance, fit: fit, usedFallback: true)
    }

    /// `t` is local apparent solar time on an equinox day at 45° N (PLAN §6.2).
    static func h24(points: [TimePoint], appearance: Appearance?) -> Result {
        let latitude = 45.0
        let mapper = PhaseMapper(minimum: -(90 - latitude), maximum: 90 - latitude)!
        let items = points.map { p -> Phased in
            var h = (p.time - 0.5) * 360
            h = (h + 540).truncatingRemainder(dividingBy: 360) - 180
            let altitude = SolarCalculator.position(latitude: latitude, declination: 0, hourAngle: h).altitude
            return Phased(index: p.index, phase: SolarPhase(half: h < 0 ? .rising : .setting,
                                                            level: mapper.level(forAltitude: altitude)),
                          original: .clock(secondsOfDay: p.time * 86_400))
        }
        return Result(kind: .h24, items: items, appearance: appearance, fit: nil, usedFallback: false)
    }
}
