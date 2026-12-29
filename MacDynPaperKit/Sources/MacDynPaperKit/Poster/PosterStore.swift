import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What the iOS app hands to its poster, in their App Group.
///
/// The app writes here, the poster reads; only its log and its sign of life are its own. Every file is complete before a manifest names it,
/// and manifests are replaced atomically, so the poster never sees half of a change. The original
/// images stay with the app: the poster gets one small file per image, already in screen size.
///
///     Wallpapers/<project-id>/wallpaper.json    PosterWallpaper
///     Wallpapers/<project-id>/<uuid>.heic       one image
///     poster.json                               PosterSettings
///     weather.json                              PosterWeather
///     refresh.json                              AppRefresh
///     presence.json                             PosterPresence, written by the poster
///     Log/                                      written by the poster (PosterLog)
public struct PosterStore: Sendable {
    public static let appGroup = "group.de.cafe-megabyte.MacDynPaper"

    public let root: URL

    public init(root: URL) { self.root = root }

    /// The store in the App Group; `nil` if this process may not use the group.
    public static func shared() -> PosterStore? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup).map(PosterStore.init(root:))
    }

    /// Readable at any time, also before the first unlock after a restart: a wallpaper is no secret.
    #if os(iOS)
    private static let writing: Data.WritingOptions = [.atomic, .noFileProtection]
    #else
    private static let writing: Data.WritingOptions = .atomic
    #endif

    // MARK: - Settings

    private var settingsURL: URL { root.appendingPathComponent("poster.json") }

    /// Throws if the file is missing or not readable, so that the poster can say why it shows nothing.
    public func loadSettings() throws -> PosterSettings {
        try ProjectStore.decoder.decode(PosterSettings.self, from: Data(contentsOf: settingsURL))
    }

    public func save(_ settings: PosterSettings) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ProjectStore.encoder.encode(settings).write(to: settingsURL, options: Self.writing)
    }

    // MARK: - Weather

    private var weatherURL: URL { root.appendingPathComponent("weather.json") }

    /// The last weather loaded; `nil` without any. A lack of weather is never an error.
    public func loadWeather() -> PosterWeather? {
        (try? Data(contentsOf: weatherURL)).flatMap { try? ProjectStore.decoder.decode(PosterWeather.self, from: $0) }
    }

    public func save(_ weather: PosterWeather?) throws {
        if let weather {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try ProjectStore.encoder.encode(weather).write(to: weatherURL, options: Self.writing)
        } else if FileManager.default.fileExists(atPath: weatherURL.path) {
            try FileManager.default.removeItem(at: weatherURL)
        }
    }

    // MARK: - Background time

    private var presenceURL: URL { root.appendingPathComponent("presence.json") }
    private var refreshURL: URL { root.appendingPathComponent("refresh.json") }

    public func loadPresence() -> PosterPresence? {
        (try? Data(contentsOf: presenceURL)).flatMap { try? ProjectStore.decoder.decode(PosterPresence.self, from: $0) }
    }

    public func save(_ presence: PosterPresence) throws {
        try ProjectStore.encoder.encode(presence).write(to: presenceURL, options: Self.writing)
    }

    public func loadRefresh() -> AppRefresh? {
        (try? Data(contentsOf: refreshURL)).flatMap { try? ProjectStore.decoder.decode(AppRefresh.self, from: $0) }
    }

    public func save(_ refresh: AppRefresh) throws {
        try ProjectStore.encoder.encode(refresh).write(to: refreshURL, options: Self.writing)
    }

    // MARK: - Wallpapers

    private var wallpapersDirectory: URL { root.appendingPathComponent("Wallpapers", isDirectory: true) }
    private func folder(for id: UUID) -> URL { wallpapersDirectory.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func manifestURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("wallpaper.json") }

    public func wallpaper(_ id: UUID) throws -> PosterWallpaper {
        try ProjectStore.decoder.decode(PosterWallpaper.self, from: Data(contentsOf: manifestURL(for: id)))
    }

    public func imageURL(of entryID: UUID, in wallpaper: PosterWallpaper) -> URL? {
        wallpaper.files[entryID.uuidString].map { folder(for: wallpaper.project.id).appendingPathComponent($0) }
    }

    /// All wallpapers there are, by name, for the editor of iOS.
    public func wallpapers() -> [PosterWallpaper] {
        ((try? FileManager.default.contentsOfDirectory(atPath: wallpapersDirectory.path)) ?? [])
            .compactMap { UUID(uuidString: $0).flatMap { try? wallpaper($0) } }
            .sorted { $0.project.name.localizedStandardCompare($1.project.name) == .orderedAscending }
    }

    /// The wallpaper chosen for a lock screen, or the default one if there is no choice or it was deleted.
    public func wallpaper(chosen: UUID?, _ settings: PosterSettings) throws -> PosterWallpaper {
        if let chosen, FileManager.default.fileExists(atPath: manifestURL(for: chosen).path) { return try wallpaper(chosen) }
        return try wallpaper(settings.defaultWallpaperID)
    }

    public func removeWallpaper(_ id: UUID) throws {
        guard FileManager.default.fileExists(atPath: folder(for: id).path) else { return }
        try FileManager.default.removeItem(at: folder(for: id))
    }

    /// Makes `project` available to the poster: scales and crops its images to `size` and writes the
    /// manifest last. Slow and hungry for memory, so only the app does it. Images that look the same
    /// as before keep their file, so changing a time costs next to nothing.
    public func publish(_ project: WallpaperProject, from projects: ProjectStore, size: PixelSize,
                        progress: (Int, Int) -> Void = { _, _ in }) throws {
        let folder = folder(for: project.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let crop = project.phoneCrop ?? .centered
        let old = (try? wallpaper(project.id)).flatMap { $0.size == size && $0.project.phoneCrop ?? .centered == crop ? $0 : nil }
        var files: [String: String] = [:]
        let pending = project.entries.filter { entry in
            guard let old, old.project.entry(entry.id)?.source == entry.source, let url = imageURL(of: entry.id, in: old),
                  FileManager.default.fileExists(atPath: url.path) else { return true }
            files[entry.id.uuidString] = url.lastPathComponent
            return false
        }
        var added: [String] = []
        do {
            for (i, entry) in pending.enumerated() {
                try autoreleasepool {
                    let (url, index) = projects.sourceURL(of: entry, in: project.id)
                    guard let image = HEICBuilder.fill(try HEICReader(url: url).image(at: index), to: size, crop: crop),
                          let data = Self.heic(image) else { throw HEICBuilder.BuildError.cannotRender(i) }
                    let name = "\(UUID().uuidString).heic"
                    added.append(name)
                    files[entry.id.uuidString] = name
                    try data.write(to: folder.appendingPathComponent(name), options: Self.writing)
                }
                progress(i + 1, pending.count)
            }
            let wallpaper = PosterWallpaper(project: project, size: size, files: files)
            try ProjectStore.encoder.encode(wallpaper).write(to: manifestURL(for: project.id), options: Self.writing)
        } catch {
            for name in added { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            throw error
        }
        // The images of the previous version. A poster that just read the old manifest finds its
        // image gone, keeps the one it shows and reads again at the next occasion.
        let keep = Set(files.values).union(["wallpaper.json"])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private static func heic(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: HEICBuilder.quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// A wallpaper as the poster needs it.
public struct PosterWallpaper: Codable, Sendable {
    public var project: WallpaperProject
    /// Size of the prepared images.
    public var size: PixelSize
    /// Entry ID → file name.
    public var files: [String: String]
}

/// What applies to all wallpapers on this iPhone.
public struct PosterSettings: Codable, Hashable, Sendable {
    /// Where the images follow the sun.
    public var coordinate: Coordinate
    /// Shown as long as the lock screen has no choice of its own.
    public var defaultWallpaperID: UUID
    /// Testing: show every image in turn, each for this many seconds. `nil` → follow the sun.
    public var testInterval: TimeInterval?
    /// Testing: writes on the wallpaper which image it shows and why.
    public var showsDetails = false
    /// Whether the poster and the app add to the log; `nil` (not stored) means yes.
    public var logsStored: Bool?
    public var logs: Bool {
        get { logsStored ?? true }
        set { logsStored = newValue ? nil : false }
    }
    /// Where the weather comes from; `nil` (not stored) means off.
    public var weatherStored: WeatherSettings?
    public var weather: WeatherSettings {
        get { weatherStored ?? WeatherSettings() }
        set { weatherStored = newValue.source == .off ? nil : newValue }
    }

    public init(coordinate: Coordinate, defaultWallpaperID: UUID) {
        self.coordinate = coordinate
        self.defaultWallpaperID = defaultWallpaperID
    }

    /// `dimming`: from ``PosterWeather/dimming(for:now:)``.
    public func timeline(of project: WallpaperProject, around date: Date, dimming: SkyDimming? = nil) -> WallpaperTimeline? {
        if let testInterval { return WallpaperTimeline(cycling: project, every: testInterval, around: date) }
        return WallpaperTimeline(project: project, coordinate: coordinate, around: date, dimming: dimming)
    }
}

/// The weather the app loaded last (PLAN §17).
public struct PosterWeather: Codable, Hashable, Sendable {
    /// What was asked for.
    public var settings: WeatherSettings
    public var report: WeatherReport

    /// Longer than on the Mac: iOS decides when the app may load, the iPhone may be offline, and a
    /// forecast from yesterday is still better than assuming a clear sky. As long as Bright Sky's
    /// forecast, and not a day: that would end in the middle of the next dusk. Where a forecast
    /// ends earlier, the sun alone counts from there.
    public static let maximumAge: TimeInterval = 36 * 3_600

    public init(settings: WeatherSettings, report: WeatherReport) {
        self.settings = settings
        self.report = report
    }

    /// The darkening to apply; `nil` if the weather is too old, or for another place or source.
    public func dimming(for settings: PosterSettings, now: Date) -> SkyDimming? {
        guard settings.weather.source != .off, self.settings == settings.weather,
              report.coordinate.distance(to: WeatherClient.rounded(settings.coordinate)) < 5,
              now.timeIntervalSince(report.fetched) < Self.maximumAge else { return nil }
        return report.dimming
    }
}
