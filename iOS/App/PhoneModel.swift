import BackgroundTasks
import MacDynPaperKit
import Observation
import UIKit

/// The state of the app. Projects with their original images are in the app's own container; the
/// poster only gets what `PosterStore` holds.
@MainActor @Observable final class PhoneModel {
    struct Notice {
        var title: String
        var message: String
    }

    enum LocationSource { case manual, automatic, lastFix, timeZone }

    private(set) var wallpapers: [WallpaperProject] = []
    /// What the poster gets.
    private(set) var settings: PosterSettings?
    /// What only the app needs: how to find the place, and the weather source.
    private(set) var appSettings: AppSettings
    private(set) var isReady = false
    /// Why the app cannot work at all.
    private(set) var failure: String?
    /// Images prepared so far, while that is going on.
    private(set) var progress: (done: Int, count: Int)?
    private(set) var isWorking = false
    var notice: Notice?
    var path: [Route] = []

    /// The poster's log, newest first.
    private(set) var events: [PosterEvent] = []
    private(set) var report = PosterReport([])

    let location = LocationProvider()
    let weather = WeatherService()
    /// Darkening by the weather, as the poster applies it.
    private(set) var dimming: SkyDimming?

    /// Of the screen, in pixels.
    private(set) var screen = CGSize(width: 1_206, height: 2_622)

    private let store: PosterStore?
    private let log: PosterLog?
    private let projects = ProjectStore()
    private var library: Library?

    init() {
        store = PosterStore.shared()
        log = store.map(PosterLog.init)
        appSettings = projects.loadSettings()
    }

    // MARK: - Start

    func prepare() async {
        guard library == nil else { return }
        guard let store else {
            failure = String(localized: "The app has no access to its App Group. Check “Signing & Capabilities” in Xcode.")
            return
        }
        guard let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first else { return }
        screen = scene.screen.nativeBounds.size
        let library = Library(poster: store, size: PixelSize(width: Int(screen.width), height: Int(screen.height)))
        self.library = library

        // Left behind if the app was ended while sharing or importing.
        for name in ["Export", "Photos"] {
            try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(name))
        }

        // The sample comes with the first launch only, so that it can be deleted.
        let isFirstLaunch = (try? store.loadSettings()) == nil
        let sampleName = String(localized: "Desert")
        await run { library, progress in
            if isFirstLaunch, await library.list().isEmpty { try await library.addSample(named: sampleName) }
            try await library.publishOutdated(progress)
        }
        log?.clear(before: Date().addingTimeInterval(-14 * 86_400))
        try? log?.writeLockProbe()

        location.onFix = { [weak self] in self?.didFind($0) }
        weather.onChange = { [weak self] in self?.weatherDidLoad() }
        isReady = true
        didBecomeActive()
    }

    /// The app is on screen again: new events, maybe another place, and the weather if it is due.
    func didBecomeActive() {
        guard isReady else { return }
        reloadLog()
        if appSettings.locationMode == .automatic { location.start() }
        weather.refresh(appSettings.weather, at: resolvedLocation.coordinate)
        updateDimming()
    }

    // MARK: - Working

    /// Runs a change in the library, shows its progress and any error, and reloads the list.
    @discardableResult
    private func run<T: Sendable>(_ work: @Sendable (Library, @escaping Library.Progress) async throws -> T) async -> T? {
        guard let library else { return nil }
        // Preparing 16 images takes a few seconds; leaving the app must not interrupt it.
        let task = UIApplication.shared.beginBackgroundTask()
        isWorking = true
        defer {
            isWorking = false
            progress = nil
            UIApplication.shared.endBackgroundTask(task)
        }
        var result: T?
        do {
            result = try await work(library) { done, count in
                Task { @MainActor in if self.isWorking { self.progress = (done, count) } }
            }
        } catch {
            show(String(localized: "Something went wrong"), ErrorText.describe(error))
        }
        wallpapers = await library.list()
        syncSettings()
        return result
    }

    private func show(_ title: String, _ message: String) { notice = Notice(title: title, message: message) }

    // MARK: - Settings of the poster

    /// Brings the poster's settings up to date and writes them if they changed.
    private func syncSettings(_ change: (inout PosterSettings) -> Void = { _ in }) {
        guard let store else { return }
        let coordinate = resolvedLocation.coordinate
        var new = settings ?? (try? store.loadSettings())
            ?? PosterSettings(coordinate: coordinate, defaultWallpaperID: wallpapers.first?.id ?? UUID())
        new.coordinate = coordinate
        new.weather = appSettings.weather
        if !wallpapers.contains(where: { $0.id == new.defaultWallpaperID }), let first = wallpapers.first {
            new.defaultWallpaperID = first.id
        }
        change(&new)
        guard new != settings else { return }
        do {
            try store.save(new)
            settings = new
        } catch {
            show(String(localized: "Something went wrong"), error.localizedDescription)
        }
        updateDimming()
    }

    func changeTesting(_ change: (inout PosterSettings) -> Void) { syncSettings(change) }

    private func changeAppSettings(_ change: (inout AppSettings) -> Void) {
        change(&appSettings)
        do { try projects.saveSettings(appSettings) } catch { show(String(localized: "Something went wrong"), error.localizedDescription) }
    }

    // MARK: - Wallpapers

    func wallpaper(_ id: UUID) -> WallpaperProject? { wallpapers.first { $0.id == id } }

    func add(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        let day = today(at: Date())
        guard let added = await run({ try await $0.add(urls, day: day, $1) }) else { return }
        if !added.failures.isEmpty {
            show(String(localized: "Some Files Were Not Imported"), added.failures.joined(separator: "\n"))
        } else if !added.approximate.isEmpty {
            show(String(localized: "Check the Times"),
                 String(localized: "The metadata of these files does not describe a real sun path. The images were placed approximately:")
                     + "\n" + added.approximate.joined(separator: "\n"))
        }
        if let last = added.last { path = [.wallpaper(last)] }
    }

    /// Opened from another app or by AirDrop. iOS puts a copy into the app's inbox.
    func open(_ url: URL) async {
        while !isReady, failure == nil { try? await Task.sleep(for: .milliseconds(200)) }
        await add([url])
        let documents = URL.documentsDirectory.resolvingSymlinksInPath().path
        if url.resolvingSymlinksInPath().path.hasPrefix(documents + "/Inbox/") { try? FileManager.default.removeItem(at: url) }
    }

    func delete(_ id: UUID) async {
        path.removeAll { $0 == .wallpaper(id) }
        await run { library, _ in try await library.delete(id) }
    }

    func rename(_ id: UUID, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        await run { try await $0.update(id, $1) { $0.name = name } }
    }

    func setCrop(_ crop: ImageCrop?, of id: UUID) async {
        await run { try await $0.update(id, $1) { $0.phoneCrop = crop } }
    }

    // MARK: - Images

    func addImages(_ urls: [URL], to id: UUID) async {
        guard !urls.isEmpty else { return }
        let day = today(at: Date())
        await run { try await $0.addImages(urls, to: id, day: day, $1) }
    }

    func removeImage(_ entryID: UUID, from id: UUID) async {
        await run { try await $0.removeImage(entryID, from: id, $1) }
    }

    /// Shows an image at this time of today, by the sun alone. Returns why that is not possible.
    func setTime(hour: Int, minute: Int, of entryID: UUID, in project: WallpaperProject) async -> String? {
        let day = today(at: Date())
        do {
            guard let instant = day.instant(hour: hour, minute: minute) else { throw PhaseRules.EditError.outsideDay }
            let phase = try PhaseRules.phase(for: instant, entryID: entryID, in: project, on: day)
            await run {
                try await $0.update(project.id, $1) { project in
                    if let i = project.entries.firstIndex(where: { $0.id == entryID }) { project.entries[i].phase = phase }
                }
            }
            return nil
        } catch {
            return ErrorText.describe(error)
        }
    }

    func original(of entry: ImageEntry, in id: UUID) async -> CGImage? {
        guard let library else { return nil }
        return await ImageLoader.run { library.original(of: entry, in: id) }
    }

    // MARK: - Export

    /// Writes a `.dynpaper` file for the share sheet; remove its folder when done.
    func export(_ id: UUID) async -> URL? {
        await run { library, _ in try await library.export(id) }
    }

    // MARK: - What the poster shows

    struct Current: Equatable {
        var file: URL
        var number: Int
        var count: Int
        var until: Date
        var entryID: UUID
    }

    func today(at date: Date) -> SolarDay { .containing(date, at: resolvedLocation.coordinate) }

    func current(_ project: WallpaperProject, at date: Date) -> Current? {
        guard let slot = settings?.timeline(of: project, around: date, dimming: dimming)?.slot(at: date),
              let file = file(of: slot.entryID, in: project.id),
              let index = project.sortedEntries.firstIndex(where: { $0.id == slot.entryID }) else { return nil }
        return Current(file: file, number: index + 1, count: project.entries.count, until: slot.end, entryID: slot.entryID)
    }

    /// The image as prepared for the poster.
    func file(of entryID: UUID, in id: UUID) -> URL? {
        guard let store, let wallpaper = try? store.wallpaper(id) else { return nil }
        return store.imageURL(of: entryID, in: wallpaper)
    }

    // MARK: - Location (PLAN §11)

    var resolvedLocation: (coordinate: Coordinate, source: LocationSource) {
        if appSettings.locationMode == .manual, let place = appSettings.manualLocation { return (place.coordinate, .manual) }
        if let fix = location.coordinate { return (fix, .automatic) }
        if let last = appSettings.lastFix { return (last.coordinate, .lastFix) }
        return (Self.timeZoneCoordinate, .timeZone)
    }

    func setLocationMode(_ mode: AppSettings.LocationMode) {
        changeAppSettings { $0.locationMode = mode }
        mode == .automatic ? location.start() : location.stop()
        placeDidChange()
    }

    func setManualLocation(_ place: Place) {
        changeAppSettings {
            $0.locationMode = .manual
            $0.manualLocation = place
        }
        location.stop()
        placeDidChange()
    }

    private func didFind(_ coordinate: Coordinate) {
        changeAppSettings { $0.lastFix = LocationFix(coordinate: coordinate, timestamp: Date()) }
        placeDidChange()
    }

    private func placeDidChange() {
        syncSettings()
        weather.refresh(appSettings.weather, at: resolvedLocation.coordinate)
    }

    /// The time zone's principal city. iOS may not have the table of the Mac, so the app brings it along.
    private static let timeZoneCoordinate: Coordinate = {
        if let url = Bundle.main.url(forResource: "zone", withExtension: "tab"),
           let table = try? String(contentsOf: url, encoding: .utf8),
           let coordinate = TimeZoneLocation.coordinate(for: TimeZone.current.identifier, in: table) {
            return coordinate
        }
        // Zones without a place, e.g. "GMT": the meridian of the UTC offset.
        return Coordinate(latitude: 45, longitude: Double(TimeZone.current.secondsFromGMT()) / 240)
    }()

    // MARK: - Weather (PLAN §17)

    func setWeather(_ value: WeatherSettings) {
        changeAppSettings { $0.weather = value }
        syncSettings()
        if value.source == .off { try? store?.save(nil as PosterWeather?) }
        refreshWeather(force: true)
        updateDimming()
    }

    func refreshWeather(force: Bool) {
        weather.refresh(appSettings.weather, at: resolvedLocation.coordinate, force: force)
    }

    private func weatherDidLoad() {
        if let report = weather.report { save(report, asked: appSettings.weather, note: "app open") }
        updateDimming()
    }

    private func save(_ report: WeatherReport, asked: WeatherSettings, note: String) {
        do {
            try store?.save(PosterWeather(settings: asked, report: report))
            logWeather("\(note), \(asked.source.rawValue), \(report.samples.count) samples")
        } catch {
            logWeather(note, error: error.localizedDescription)
        }
    }

    private func logWeather(_ note: String, error: String? = nil) {
        // iOS may have started the app in the background, without loading the settings.
        guard (settings ?? (try? store?.loadSettings()))?.logs ?? true else { return }
        var event = PosterEvent(.weather, instance: "app")
        event.note = note
        event.error = error
        log?.append(event)
    }

    private func updateDimming() {
        dimming = settings.flatMap { store?.loadWeather()?.dimming(for: $0, now: Date()) }
    }

    /// When the stored weather was loaded.
    var weatherDate: Date? { dimming == nil ? nil : store?.loadWeather()?.report.fetched }

    // MARK: - Weather in the background

    /// Asks iOS to wake the app when new weather is useful. iOS decides when, and whether at all.
    /// Not while another wallpaper is set: then the poster asks once it is back (``PosterPresence``).
    func scheduleBackgroundRefresh() {
        guard let store else { return }
        let now = Date()
        try? store.save(AppRefresh(ranAt: now))
        guard appSettings.weather.source != .off else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: AppRefresh.taskIdentifier)
            return
        }
        let presence = store.loadPresence()
        guard AppRefresh.shouldAsk(presence, now: now) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: AppRefresh.taskIdentifier)
            logWeather("no more background time, \(Self.describe(presence))")
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: AppRefresh.taskIdentifier)
        let date = WeatherSchedule.next(after: now, at: resolvedLocation.coordinate)
        request.earliestBeginDate = date
        Task {
            do {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
                try? store.save(AppRefresh(ranAt: now, askedFor: date))
                logWeather("asked for background time from \(date.formatted(date: .abbreviated, time: .shortened)), \(Self.describe(presence))")
            } catch {
                logWeather("asking for background time", error: "\(error)")
            }
        }
    }

    private static func describe(_ presence: PosterPresence?) -> String {
        guard let presence else { return "wallpaper never seen" }
        return (presence.hasEnded == true ? "another wallpaper is set, ours " : "wallpaper ") + "last seen \(Int(Date().timeIntervalSince(presence.lastSeen) / 60)) min ago, "
            + "may ask itself: \(presence.mayAsk.map { $0 ? "yes" : "no" } ?? "unknown")"
    }

    /// iOS woke the app without showing it, so nothing else is set up.
    func refreshInBackground() async {
        scheduleBackgroundRefresh()
        let asked = appSettings.weather
        guard asked.source != .off else { return }
        let presence = store?.loadPresence()
        guard presence?.isShown(at: Date()) == true else {
            logWeather("in background, nothing loaded, \(Self.describe(presence))")
            return
        }
        do {
            save(try await WeatherClient.fetch(asked, at: resolvedLocation.coordinate), asked: asked, note: "in background")
        } catch {
            logWeather("in background", error: (error as? WeatherError)?.description ?? error.localizedDescription)
        }
        updateDimming()
    }

    // MARK: - Log

    func reloadLog() {
        guard let log else { return }
        let events = log.events()
        report = PosterReport(events)
        self.events = events.reversed()
    }

    func clearLog() {
        log?.clear()
        reloadLog()
    }
}

/// The screens behind the list of wallpapers.
enum Route: Hashable {
    case wallpaper(UUID), location, weather, diagnosis, events
}
