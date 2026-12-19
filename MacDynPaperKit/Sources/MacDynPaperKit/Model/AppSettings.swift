import Foundation

public struct Place: Codable, Hashable, Sendable {
    public var coordinate: Coordinate
    public var name: String

    public init(coordinate: Coordinate, name: String) {
        self.coordinate = coordinate
        self.name = name
    }
}

public struct LocationFix: Codable, Hashable, Sendable {
    public var coordinate: Coordinate
    public var timestamp: Date

    public init(coordinate: Coordinate, timestamp: Date) {
        self.coordinate = coordinate
        self.timestamp = timestamp
    }
}

/// What the current output file was computed for (PLAN §10 catch-up).
public struct ProjectionStamp: Codable, Hashable, Sendable {
    public var solarDayStart: Date
    public var coordinate: Coordinate
    public var projectID: UUID
    public var revision: Int
    /// Where macOS' sun model (`MacOSSun`) put the sun at the day's noon: the location, or the
    /// equator on the meridian of the UTC offset. `nil` if unknown: such a stamp never matches,
    /// so the output is recomputed.
    public var macOSSunCoordinate: Coordinate?
    /// Per image, in time order: minutes the weather moved it (PLAN §17); `nil` without weather.
    public var weatherShifts: [Int]?

    public init(solarDayStart: Date, coordinate: Coordinate, projectID: UUID, revision: Int,
                macOSSunCoordinate: Coordinate? = nil, weatherShifts: [Int]? = nil) {
        self.solarDayStart = solarDayStart
        self.coordinate = coordinate
        self.projectID = projectID
        self.revision = revision
        self.macOSSunCoordinate = macOSSunCoordinate
        self.weatherShifts = weatherShifts
    }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public enum LocationMode: String, Codable, Sendable { case automatic, manual }
    public enum PauseReason: String, Codable, Sendable { case user, invalidProject }

    public var activeProjectID: UUID?
    public var locationMode: LocationMode
    public var manualLocation: Place?
    public var lastFix: LocationFix?
    /// `nil` = running.
    public var pauseReason: PauseReason?
    /// File name in `Output/`.
    public var currentOutputFile: String?
    /// File name in `Output/` of the output before the current one (kept for one cycle).
    public var previousOutputFile: String?
    public var lastProjection: ProjectionStamp?
    /// Which sun macOS is assumed to compute; `nil` (not stored) means automatic.
    public var macOSSunStored: MacOSSun.Setting?
    public var macOSSun: MacOSSun.Setting {
        get { macOSSunStored ?? .automatic }
        set { macOSSunStored = newValue }
    }
    /// Automatic light/dark mode switching (PLAN §15); `nil` (not stored) means off.
    public var appearanceStored: AppearanceSettings?
    public var appearance: AppearanceSettings {
        get { appearanceStored ?? AppearanceSettings() }
        set { appearanceStored = newValue }
    }
    /// Weather correction (PLAN §17); `nil` (not stored) means off.
    public var weatherStored: WeatherSettings?
    public var weather: WeatherSettings {
        get { weatherStored ?? WeatherSettings() }
        set { weatherStored = newValue }
    }
    /// `false` until the app has run once (first-run flow).
    public var hasLaunchedBefore: Bool

    public init() {
        locationMode = .automatic
        hasLaunchedBefore = false
    }

    public var isPaused: Bool { pauseReason != nil }
}

/// Automatic light/dark mode switching (PLAN §15).
public struct AppearanceSettings: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// Minutes after sunrise (negative: before) at which light mode starts.
    public var lightOffset: Int
    /// Minutes after the default dark-mode start, half an hour before sunset (negative: earlier).
    public var darkOffset: Int

    public init(enabled: Bool = false, lightOffset: Int = 0, darkOffset: Int = 0) {
        self.enabled = enabled
        self.lightOffset = lightOffset
        self.darkOffset = darkOffset
    }

    public var schedule: AppearanceSchedule {
        AppearanceSchedule(lightOffset: lightOffset, darkOffset: darkOffset)
    }
}
