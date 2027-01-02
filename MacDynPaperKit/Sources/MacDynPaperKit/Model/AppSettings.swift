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

/// An output that is no longer the wallpaper. macOS may still have images of it in its cache (PLAN §19).
public struct RetiredOutput: Codable, Hashable, Sendable {
    /// File name in `Output/`.
    public var file: String
    public var since: Date

    public init(file: String, since: Date) {
        self.file = file
        self.since = since
    }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public enum LocationMode: String, Codable, Sendable { case automatic, manual }
    public enum PauseReason: String, Codable, Sendable { case user, invalidProject }
    public enum CacheAccess: String, Codable, Sendable { case granted, denied }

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
    /// Cleaning up macOS' wallpaper cache (PLAN §19); `nil` (not stored) means on.
    public var cleansWallpaperCacheStored: Bool?
    public var cleansWallpaperCache: Bool {
        get { cleansWallpaperCacheStored ?? true }
        set { cleansWallpaperCacheStored = newValue }
    }
    /// Whether macOS lets the app into its cache; `nil` = the user has not been asked yet.
    public var cacheAccess: CacheAccess?
    /// The outputs whose cached images are to be deleted, oldest first.
    public private(set) var retiredOutputsStored: [RetiredOutput]?
    public var retiredOutputs: [RetiredOutput] { retiredOutputsStored ?? [] }
    /// `false` until the app has run once (first-run flow).
    public var hasLaunchedBefore: Bool

    public init() {
        locationMode = .automatic
        hasLaunchedBefore = false
    }

    public var isPaused: Bool { pauseReason != nil }

    /// How long an output is remembered after it was replaced: a Space or display that still has it
    /// can make macOS cache its images again, hours after they were deleted.
    static let retirementPeriod: TimeInterval = 7 * 24 * 3_600
    /// Only reached if the cache can't be cleaned, for example without access.
    static let maxRetiredOutputs = 1_000

    /// Makes `file` the current output. The one before the previous one retires.
    public mutating func setCurrentOutput(_ file: String, at date: Date = Date()) {
        if cleansWallpaperCache, let retired = previousOutputFile {
            retiredOutputsStored = (retiredOutputs + [RetiredOutput(file: retired, since: date)]).suffix(Self.maxRetiredOutputs)
        }
        previousOutputFile = currentOutputFile
        currentOutputFile = file
    }

    /// Forgets the retired outputs without cached images, once macOS no longer makes new ones.
    public mutating func forgetRetiredOutputs(cleaned: Set<String>, at date: Date = Date()) {
        let rest = retiredOutputs.filter { !cleaned.contains($0.file) || date.timeIntervalSince($0.since) < Self.retirementPeriod }
        retiredOutputsStored = rest.isEmpty ? nil : rest
    }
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
