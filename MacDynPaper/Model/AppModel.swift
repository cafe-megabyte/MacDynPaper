import AppKit
import MacDynPaperKit
import Observation
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case settings
    case project(UUID)
}

enum LocationSource {
    case manual, automatic, lastFix, timeZone
}

struct AlertInfo: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

/// A question with a confirm and a cancel button, and optionally another choice.
struct ConfirmationInfo: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirmTitle: String
    var action: @MainActor () -> Void
    var alternative: (title: String, action: @MainActor () -> Void)?
}

/// Where files were dropped (PLAN §12, drag and drop).
enum DropTarget {
    /// Sidebar wallpaper list or General: every file becomes a project.
    case newProjects
    /// A project's image list: single images, or exported wallpapers, which become projects.
    case project(UUID)
}

/// App state shared by the window and the background updater.
@MainActor
@Observable
final class AppModel {
    @ObservationIgnored let store = ProjectStore()
    @ObservationIgnored let location = LocationProvider()
    let weather = WeatherService()
    @ObservationIgnored private var scheduler: UpdateScheduler?

    private(set) var settings: AppSettings
    private(set) var projects: [WallpaperProject] = []
    /// Sidebar selection; several wallpapers can be selected at once.
    var selection: Set<SidebarItem> = [.settings] {
        didSet {
            guard selection != oldValue else { return }
            selectedImageID = nil
            previewDay = nil
            if selectedProjectID == nil { isPreviewOpen = false }
        }
    }
    /// The selected image of the selected wallpaper; the preview panel shows it.
    var selectedImageID: UUID?
    /// Whether the floating preview is open (PLAN §12).
    var isPreviewOpen = false {
        didSet { if isPreviewOpen != oldValue { onPreviewChange?(isPreviewOpen) } }
    }
    /// While the popover for an image's time is open. The list still gets its keys first and
    /// must not close the preview with them.
    @ObservationIgnored var isEditingTime = false
    @ObservationIgnored var onPreviewChange: ((Bool) -> Void)?
    /// Day of the year shown in the image list; `nil` follows today (PLAN §12, year preview).
    var previewDay: Int?
    var alert: AlertInfo?
    var confirmation: ConfirmationInfo?
    /// Settings to paste into other wallpapers, as they were when copied, and where they are from.
    private(set) var copiedSettings: (name: String, settings: WallpaperSettings)?

    // Status (PLAN §12 General).
    private(set) var lastUpdate: Date?
    private(set) var nextUpdate: Date?
    private(set) var lastError: String?
    private(set) var buildProgress: [UUID: Double] = [:]
    /// Refreshed on every update so that day-dependent views recompute.
    private(set) var now = Date()

    // Light/dark mode (PLAN §15).
    private(set) var nextAppearanceSwitch: AppearanceSchedule.Transition?
    private(set) var appearanceError: SystemAppearance.Failure?
    private(set) var systemSwitchesAppearance = SystemAppearance.switchesAutomatically
    /// The switch last applied, so that a manual change holds until the next switch.
    @ObservationIgnored private var appliedAppearance: AppearanceSchedule.Transition?

    @ObservationIgnored private var isCleaningCache = false
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var updatePending = false
    @ObservationIgnored private var forcePending = false
    @ObservationIgnored private var rebuildTasks: [UUID: Task<Void, Never>] = [:]
    /// The files written for the last drags, and the state of the project they were made from.
    @ObservationIgnored private var draggedFiles: [UUID: (project: WallpaperProject, file: URL)] = [:]
    /// Read once per project; the imported files never change.
    @ObservationIgnored private var importStandards: [UUID: ImportStandard] = [:]

    init() {
        settings = store.loadSettings()
        projects = store.listProjects()
    }

    func start() {
        location.onFix = { [weak self] coordinate in self?.didReceiveFix(coordinate) }
        if settings.locationMode == .automatic { location.start() }
        scheduler = UpdateScheduler(model: self)
        weather.onChange = { [weak self] in self?.weatherDidChange() }
        cleanUpOutputs()
        cleanUpWallpaperCache()
        requestUpdate()
        verifyWallpaperWhileSettling()
        updateAppearance()
        refreshWeather()
    }

    func markLaunched() {
        settings.hasLaunchedBefore = true
        saveSettings()
    }

    // MARK: - Lookup

    func project(_ id: UUID) -> WallpaperProject? { projects.first { $0.id == id } }

    var activeProject: WallpaperProject? { settings.activeProjectID.flatMap(project) }

    /// The selected wallpapers that still exist, in list order.
    var selectedProjectIDs: [UUID] {
        projects.map(\.id).filter { selection.contains(.project($0)) }
    }

    /// The selected wallpaper when exactly one is selected.
    var selectedProjectID: UUID? {
        let ids = selectedProjectIDs
        return ids.count == 1 ? ids[0] : nil
    }

    // MARK: - Location (PLAN §11)

    var resolvedLocation: (coordinate: Coordinate, source: LocationSource)? {
        if settings.locationMode == .manual, let place = settings.manualLocation {
            return (place.coordinate, .manual)
        }
        if let fix = location.coordinate { return (fix, .automatic) }
        if let last = settings.lastFix { return (last.coordinate, .lastFix) }
        if let tz = TimeZoneLocation.coordinate() { return (tz, .timeZone) }
        return nil
    }

    /// Today's solar day at the resolved location.
    var today: SolarDay? {
        resolvedLocation.map { SolarDay.containing(now, at: $0.coordinate) }
    }

    /// The solar day containing `date` at the current location (year preview, PLAN §12).
    func solarDay(containing date: Date) -> SolarDay? {
        resolvedLocation.map { SolarDay.containing(date, at: $0.coordinate) }
    }

    /// The solar day the image list shows: today's, or that of the year preview.
    var shownDay: SolarDay? {
        solarDay(containing: previewDay.map(date(ofDay:)) ?? now)
    }

    /// Local noon of the given day of the current year.
    func date(ofDay day: Int) -> Date {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .year, for: now)?.start ?? now
        let d = calendar.date(byAdding: .day, value: day - 1, to: start) ?? now
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: d) ?? d
    }

    /// The sun macOS is assumed to compute (PLAN §13 R6), at the resolved location.
    var macOSSunModel: MacOSSun.Model? {
        resolvedLocation.map {
            settings.macOSSun.model(location: $0.coordinate, locationServicesEnabled: location.servicesEnabled)
        }
    }

    func setMacOSSun(_ setting: MacOSSun.Setting) {
        settings.macOSSun = setting
        saveSettings()
        requestUpdate(force: true)
    }

    func setLocationMode(_ mode: AppSettings.LocationMode) {
        settings.locationMode = mode
        saveSettings()
        if mode == .automatic { location.start() } else { location.stop() }
        requestUpdate(force: true)
        updateAppearance()
        refreshWeather()
    }

    func setManualLocation(_ place: Place) {
        settings.manualLocation = place
        settings.locationMode = .manual
        saveSettings()
        location.stop()
        requestUpdate(force: true)
        updateAppearance()
        refreshWeather()
    }

    private func didReceiveFix(_ coordinate: Coordinate) {
        settings.lastFix = LocationFix(coordinate: coordinate, timestamp: Date())
        saveSettings()
        // The projection stamp ignores moves below 25 km, so this only recomputes on real moves.
        requestUpdate()
        updateAppearance()
        // Reloads only after a move of 2 km or more.
        refreshWeather()
    }

    // MARK: - Weather (PLAN §17)

    /// The weather's darkening at the current location, `nil` when off or without data.
    var dimming: SkyDimming? {
        weather.dimming(for: settings.weather, at: resolvedLocation?.coordinate)
    }

    func setWeather(_ value: WeatherSettings) {
        settings.weather = value
        saveSettings()
        refreshWeather(force: true)
        // Off, or a source without data yet: back to the sun alone at once.
        weatherDidChange()
    }

    /// Loads the weather if due (wake, location change), or always with `force`.
    func refreshWeather(force: Bool = false) {
        weather.refresh(settings.weather, at: resolvedLocation?.coordinate, force: force)
    }

    /// New weather: move the light/dark switches and rewrite the wallpaper if its times moved.
    private func weatherDidChange() {
        updateAppearance()
        requestUpdate()
    }

    // MARK: - Light and dark mode (PLAN §15)

    func setAppearance(_ appearance: AppearanceSettings) {
        let wasEnabled = settings.appearance.enabled
        settings.appearance = appearance
        saveSettings()
        // Switching on, or moving a switch, applies the mode due now.
        if appearance.enabled { appliedAppearance = nil }
        guard appearance.enabled, !wasEnabled else {
            if !appearance.enabled { appearanceError = nil }
            updateAppearance()
            return
        }
        // Switching on: ask for permission at once, even if no switch is due right now.
        Task {
            appearanceError = await SystemAppearance.requestPermission()
            updateAppearance()
        }
    }

    /// Updates the permission notice without asking (the user may have changed it in System Settings).
    func refreshAppearancePermission() {
        guard settings.appearance.enabled else { return }
        Task {
            let denied = await SystemAppearance.isDenied()
            if denied, appearanceError == nil {
                appearanceError = SystemAppearance.Failure(code: Int(errAEEventNotPermitted), message: "")
            } else if !denied, appearanceError?.isNotPermitted == true {
                appearanceError = nil
                appliedAppearance = nil
                updateAppearance()
            }
        }
    }

    /// Today's switches at the current location, with the user's offsets.
    var appearanceTransitions: [AppearanceSchedule.Transition] {
        guard let today else { return [] }
        return appearanceSchedule.transitions(on: today)
    }

    /// The user's switches, moved by the weather.
    private var appearanceSchedule: AppearanceSchedule {
        var schedule = settings.appearance.schedule
        schedule.dimming = dimming
        return schedule
    }

    /// Applies the mode due now if a switch has passed since the last one applied, and arms the
    /// timer for the next switch. Between switches a manual change in System Settings holds.
    func updateAppearance() {
        refreshSystemAppearance()
        let appearance = settings.appearance
        guard appearance.enabled, let (coordinate, _) = resolvedLocation else {
            nextAppearanceSwitch = nil
            scheduler?.scheduleAppearance(at: nil)
            return
        }
        let date = Date()
        now = date
        let schedule = appearanceSchedule
        nextAppearanceSwitch = schedule.next(after: date, coordinate: coordinate)
        scheduler?.scheduleAppearance(at: nextAppearanceSwitch?.date)

        guard let due = schedule.current(at: date, coordinate: coordinate), !Self.isSame(due, appliedAppearance) else { return }
        // The weather moved a switch already made back into the future: keep it, do not switch back.
        if let next = nextAppearanceSwitch, Self.isSame(next, appliedAppearance) { return }
        appliedAppearance = due
        guard SystemAppearance.current != due.mode else { appearanceError = nil; return }
        Task {
            do throws(SystemAppearance.Failure) {
                try await SystemAppearance.set(due.mode)
                appearanceError = nil
            } catch {
                appearanceError = error
                // Try again at the next trigger (wake, timer, settings change).
                if appliedAppearance == due { appliedAppearance = nil }
            }
            refreshSystemAppearance()
        }
    }

    func refreshSystemAppearance() {
        systemSwitchesAppearance = SystemAppearance.switchesAutomatically
    }

    /// The same switch, even if a small location or clock change moved it a little. Switches of
    /// the same mode are about a day apart.
    private static func isSame(_ a: AppearanceSchedule.Transition, _ b: AppearanceSchedule.Transition?) -> Bool {
        guard let b else { return false }
        return a.mode == b.mode && abs(a.date.timeIntervalSince(b.date)) < 6 * 3_600
    }

    // MARK: - Pause / activation

    var isPaused: Bool { settings.pauseReason != nil }

    func setPaused(_ paused: Bool) {
        settings.pauseReason = paused ? .user : nil
        saveSettings()
        // Also when pausing: the run ends early and refreshes the "next update" display.
        requestUpdate(force: !paused)
    }

    func setActive(_ id: UUID) {
        guard let project = project(id) else { return }
        guard project.isActivatable else {
            showAlert(String(localized: "Cannot Activate"),
                      String(localized: "A dynamic wallpaper needs at least two images."))
            return
        }
        settings.activeProjectID = id
        if settings.pauseReason == .invalidProject { settings.pauseReason = nil }
        saveSettings()
        requestUpdate(force: true)
    }

    // MARK: - Updating (PLAN §8.2, §9, §10)

    /// Recomputes if the solar day, location or project changed since the last output
    /// (or always with `force`), otherwise re-applies the current output. Coalesced.
    func requestUpdate(force: Bool = false) {
        forcePending = forcePending || force
        if updateTask != nil {
            updatePending = true
            return
        }
        updateTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                updatePending = false
                let force = forcePending
                forcePending = false
                await performUpdate(force: force)
            } while updatePending
            updateTask = nil
            scheduleNext()
        }
    }

    /// Re-applies the current output without recomputing (Space or screen change, PLAN §9).
    func reapplyCurrent() {
        guard !isPaused, let name = settings.currentOutputFile else { return }
        let url = store.outputDirectory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        WallpaperApplier.apply(url)
    }

    /// Seconds after launch or wake at which the wallpaper is checked again.
    private static let settleChecks: [Double] = [5, 15, 30, 60, 120, 300]

    /// After login, wake or a system update, macOS may put its own wallpaper back after
    /// MacDynPaper has set its own. Checks a few times over the next minutes and re-applies (PLAN §9).
    func verifyWallpaperWhileSettling() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            var elapsed = 0.0
            for check in Self.settleChecks {
                try? await Task.sleep(for: .seconds(check - elapsed))
                elapsed = check
                guard !Task.isCancelled, let self else { return }
                reapplyIfReplaced()
            }
        }
    }

    /// Re-applies the current output if a screen shows another wallpaper.
    private func reapplyIfReplaced() {
        // A running update applies a new output itself; macOS may still report the old one for a moment.
        guard updateTask == nil, !isPaused, let name = settings.currentOutputFile else { return }
        let url = store.outputDirectory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        WallpaperApplier.applyIfReplaced(url)
    }

    private func performUpdate(force: Bool) async {
        now = Date()
        if settings.pauseReason == .invalidProject, activeProject?.isActivatable == true {
            settings.pauseReason = nil
            saveSettings()
        }
        guard !isPaused else { return }
        guard var project = activeProject else { return }
        guard project.isActivatable else {
            settings.pauseReason = .invalidProject
            saveSettings()
            return
        }
        guard let (coordinate, _) = resolvedLocation else {
            lastError = String(localized: "No location is available. Choose a place under Location.")
            return
        }
        if !project.masterIsCurrent {
            guard let rebuilt = await rebuild(project.id) else { return }
            project = rebuilt
        }

        let date = Date()
        let day = SolarDay.containing(date, at: coordinate)
        let sunModel = settings.macOSSun.model(location: coordinate, locationServicesEnabled: location.servicesEnabled)
        let dimming = self.dimming
        let shifts = dimming.flatMap { Projector.project(project, on: day, model: sunModel, dimming: $0) }?
            .items.map { Int(($0.weatherShift / 60).rounded()) }
        let stamp = ProjectionStamp(solarDayStart: day.start, coordinate: coordinate,
                                    projectID: project.id, revision: project.revision,
                                    macOSSunCoordinate: MacOSSun.coordinate(at: day.noon, model: sunModel),
                                    weatherShifts: shifts)
        if !force, let last = settings.lastProjection, Self.matches(last, stamp), currentOutputExists {
            if lastUpdate == nil { lastUpdate = currentOutputDate }
            reapplyCurrent()
            return
        }

        let store = self.store
        let projectCopy = project
        let result = await Task.detached(priority: .utility) {
            try WallpaperUpdater(store: store).makeOutput(for: projectCopy, at: coordinate, model: sunModel, date: date,
                                                          dimming: dimming)
        }.result

        switch result {
        case .success(let output):
            let failures = WallpaperApplier.apply(output.url)
            settings.setCurrentOutput(output.url.lastPathComponent)
            settings.lastProjection = stamp
            saveSettings()
            lastUpdate = Date()
            lastError = failures.first.map { String(localized: "Could not set the wallpaper: \($0.message)") }
            cleanUpOutputs()
            cleanUpWallpaperCache()
        case .failure(let error):
            lastError = ErrorText.describe(error)
        }
    }

    private var currentOutputExists: Bool {
        guard let name = settings.currentOutputFile else { return false }
        return FileManager.default.fileExists(atPath: store.outputDirectory.appendingPathComponent(name).path)
    }

    /// When the still-valid output was made (shown as "last update" after a relaunch).
    private var currentOutputDate: Date? {
        guard let name = settings.currentOutputFile else { return nil }
        let url = store.outputDirectory.appendingPathComponent(name)
        return try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func matches(_ a: ProjectionStamp, _ b: ProjectionStamp) -> Bool {
        abs(a.solarDayStart.timeIntervalSince(b.solarDayStart)) < 60
            && a.projectID == b.projectID
            && a.revision == b.revision
            && a.coordinate.distance(to: b.coordinate) < 25
            && Self.near(a.macOSSunCoordinate, b.macOSSunCoordinate)
            && Self.sameShifts(a.weatherShifts, b.weatherShifts)
    }

    /// The weather moved no image by 2 minutes or more since the last output.
    private static func sameShifts(_ a: [Int]?, _ b: [Int]?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 2 }
    }

    /// Both recorded and less than 25 km apart.
    private static func near(_ a: Coordinate?, _ b: Coordinate?) -> Bool {
        guard let a, let b else { return false }
        return a.distance(to: b) < 25
    }

    /// Next run: solar midnight + 1 h after the current solar day (PLAN §10).
    private func scheduleNext() {
        guard let day = today else { nextUpdate = nil; scheduler?.schedule(at: nil); return }
        let next = day.end.addingTimeInterval(3_600)
        nextUpdate = isPaused || activeProject == nil ? nil : next
        scheduler?.schedule(at: next)
    }

    /// Keeps the current and the previous output (PLAN §9). Not in the background: an output made
    /// before the files are deleted would be missing in `keep` and be deleted as well.
    private func cleanUpOutputs() {
        let keep = Set([settings.currentOutputFile, settings.previousOutputFile].compactMap { $0 })
        WallpaperUpdater(store: store).cleanOutputs(keeping: keep)
    }

    // MARK: - macOS' wallpaper cache (PLAN §19)

    var needsCacheAccess: Bool { settings.cleansWallpaperCache && settings.cacheAccess != .granted }

    func setCleansWallpaperCache(_ enabled: Bool) {
        settings.cleansWallpaperCache = enabled
        saveSettings()
        // The panel is modal: let the switch finish first.
        if needsCacheAccess { Task { requestCacheAccess() } } else { cleanUpWallpaperCache() }
    }

    /// Asks once, when the window opens and there is something to clean up. After that, General shows a hint.
    func offerCacheAccess() {
        guard needsCacheAccess, settings.cacheAccess == nil, !settings.retiredOutputs.isEmpty,
              confirmation == nil, alert == nil else { return }
        settings.cacheAccess = .denied
        saveSettings()
        confirmation = ConfirmationInfo(
            title: String(localized: "Clean up the macOS wallpaper cache?"),
            message: String(localized: "macOS keeps a large copy of every picture it has shown on the desktop and never deletes it. Over time these can take up many gigabytes. MacDynPaper can delete the copies of its own wallpapers if you allow it once.\n\nThe folder is already chosen in the next window. Just click Allow there."),
            confirmTitle: String(localized: "Continue"),
            action: { [weak self] in
                // After the question has closed.
                Task { self?.requestCacheAccess() }
            })
    }

    /// Choosing the folder in an open panel is what gives the app access, also after a relaunch.
    func requestCacheAccess() {
        let folder = WallpaperCacheCleaner.systemDirectory
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder
        panel.message = String(localized: "Click Allow to let MacDynPaper delete the copies of its old wallpapers in this folder.")
        panel.prompt = String(localized: "Allow")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL.path == folder.standardizedFileURL.path else {
            showAlert(String(localized: "Wrong Folder"),
                      String(localized: "The copies are only in the folder that was chosen at first. Try again without choosing another one."))
            return
        }
        settings.cacheAccess = .granted
        saveSettings()
        cleanUpWallpaperCache()
    }

    /// Deletes the images macOS has cached of outputs that are no longer the wallpaper.
    private func cleanUpWallpaperCache() {
        let names = settings.retiredOutputs.map(\.file)
        guard settings.cleansWallpaperCache, settings.cacheAccess == .granted, !names.isEmpty, !isCleaningCache else { return }
        isCleaningCache = true
        let directory = store.outputDirectory
        Task {
            let result = await Task.detached(priority: .utility) { try WallpaperCacheCleaner().clean(names, in: directory) }.result
            isCleaningCache = false
            switch result {
            case .success(let result): settings.forgetRetiredOutputs(cleaned: result.cleaned)
            case .failure(WallpaperCacheCleaner.CleanError.accessDenied): settings.cacheAccess = .denied
            case .failure: return
            }
            saveSettings()
        }
    }

    // MARK: - Projects (PLAN §12)

    func reloadProjects() {
        projects = store.listProjects()
    }

    func createEmptyProject() {
        perform {
            let project = try store.createEmpty(name: String(localized: "New Wallpaper"))
            reloadProjects()
            selection = [.project(project.id)]
        }
    }

    func importWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.heic, .heif, .dynpaper]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a dynamic wallpaper (.heic) or an exported wallpaper (.dynpaper) to import.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        warnAboutTakenNames([url]) { [weak self] _ in self?.importWallpaper(from: url) }
    }

    /// Runs `action` with the files to import. If names are already taken, asks first
    /// (PLAN §12).
    private func warnAboutTakenNames(_ files: [URL], importing action: @escaping @MainActor ([URL]) -> Void) {
        let taken = Importer.filesWithTakenNames(files, existing: projects.map(\.name))
        guard !taken.isEmpty else {
            action(files)
            return
        }
        if files.count == 1 {
            confirmation = ConfirmationInfo(
                title: String(localized: "“\(Importer.name(for: files[0]))” already exists"),
                message: String(localized: "There is already a wallpaper with this name. If you import it anyway, both have the same name in the list."),
                confirmTitle: String(localized: "Import Anyway"),
                action: { action(files) })
            return
        }
        var question = ConfirmationInfo(
            title: String(localized: "Names already taken"),
            message: String(localized: "These files would get the same name as another wallpaper:") + "\n" + Self.nameList(taken),
            confirmTitle: String(localized: "Import All \(files.count)"),
            action: { action(files) })
        let new = files.filter { !taken.contains($0) }
        if !new.isEmpty {
            // The careful choice comes first: it is the default button.
            question.alternative = (title: question.confirmTitle, action: question.action)
            question.confirmTitle = String(localized: "Import Only New Ones")
            question.action = { action(new) }
        }
        confirmation = question
    }

    /// Adds a dynamic wallpaper or an exported bundle to the store.
    private func addToStore(_ url: URL) throws -> (project: WallpaperProject, isApproximate: Bool) {
        if ProjectBundle.isBundle(url) {
            let project = try store.importBundle(from: url)
            // With images of its own it must be encoded first.
            if !project.masterIsCurrent { didChangeImages(of: project.id) }
            return (project, false)
        }
        let (project, result) = try store.importWallpaper(from: url, name: Importer.name(for: url))
        return (project, result.usedFallback)
    }

    func importWallpaper(from url: URL) {
        perform {
            let (project, isApproximate) = try addToStore(url)
            reloadProjects()
            selection = [.project(project.id)]
            if isApproximate {
                showAlert(String(localized: "Check the Times"),
                          String(localized: "The metadata of this file does not describe a real sun path. The images were placed approximately."))
            }
            if settings.activeProjectID == nil, project.isActivatable { setActive(project.id) }
        }
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        perform {
            // A name change does not affect the wallpaper, so the revision stays.
            var project = try store.load(id)
            project.name = trimmed
            try store.save(project)
            reloadProjects()
        }
    }

    func setFavorite(_ favorite: Bool, for id: UUID) {
        perform {
            // Like a name change, this does not affect the wallpaper, so the revision stays.
            var project = try store.load(id)
            project.isFavorite = favorite
            try store.save(project)
            reloadProjects()
        }
    }

    func duplicate(_ id: UUID) {
        guard let original = project(id) else { return }
        perform {
            let copy = try store.duplicate(id, name: String(localized: "\(original.name) Copy"))
            reloadProjects()
            selection = [.project(copy.id)]
        }
    }

    func delete(_ ids: [UUID]) {
        defer {
            if selection.isEmpty { selection = [.settings] }
            reloadProjects()
            scheduleNext()
        }
        perform {
            for id in ids {
                try store.delete(id)
                if settings.activeProjectID == id {
                    // The wallpaper stays in place; updates stop (PLAN §10).
                    settings.activeProjectID = nil
                    saveSettings()
                }
                selection.remove(.project(id))
            }
        }
    }

    // MARK: - Export (PLAN §16)

    /// The wallpapers among `ids` that can be exported: those with images.
    func exportable(_ ids: [UUID]) -> [WallpaperProject] {
        projects.filter { ids.contains($0.id) && !$0.entries.isEmpty }
    }

    /// Asks for the place: for one wallpaper also for the name, for several for a folder.
    func exportWithPanel(_ ids: [UUID]) {
        let projects = exportable(ids)
        guard let first = projects.first else { return }
        if projects.count == 1 {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.dynpaper]
            panel.nameFieldStringValue = ProjectBundle.fileName(for: first.name)
            panel.prompt = String(localized: "Export")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            // The panel has already asked whether to replace an existing file.
            export(projects) { _ in url }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.message = String(localized: "Choose a folder for the \(projects.count) wallpapers.")
            panel.prompt = String(localized: "Export")
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            export(projects) { ProjectBundle.unusedURL(for: $0.name, in: folder) }
        }
    }

    private func export(_ projects: [WallpaperProject], to destination: @escaping @Sendable (WallpaperProject) -> URL) {
        do {
            let staging = try ExportStaging.makeFolder()
            let files = try projects.map { ($0, try store.exportBundle(of: $0.id, into: staging)) }
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    defer { try? FileManager.default.removeItem(at: staging) }
                    for (project, file) in files { try Self.move(file, to: destination(project)) }
                }.result
                if case .failure(let error) = result { showExportError(error) }
            }
        } catch {
            showExportError(error)
        }
    }

    /// Puts a finished bundle at `destination`, replacing what is there. Never leaves a half-copied
    /// one behind, even if the volume is full or gets disconnected.
    private nonisolated static func move(_ file: URL, to destination: URL) throws {
        let fm = FileManager.default
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(destination.lastPathComponent)
        try fm.copyItem(at: file, to: copy)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: copy, options: .usingNewMetadataOnly)
        } else {
            try fm.moveItem(at: copy, to: destination)
        }
    }

    /// Writes a dragged wallpaper as a file. It is finished when the drag starts: every app takes a
    /// file, while not all of them take file promises. `nil` if there is nothing to drag.
    func itemProviderForDragging(_ project: WallpaperProject) -> NSItemProvider? {
        guard !project.entries.isEmpty else { return nil }
        // SwiftUI may ask more than once per drag.
        if let last = draggedFiles[project.id], last.project == project,
           FileManager.default.fileExists(atPath: last.file.path) {
            return NSItemProvider(object: last.file as NSURL)
        }
        do {
            let file = try store.exportBundle(of: project.id, into: ExportStaging.makeFolder())
            draggedFiles[project.id] = (project, file)
            return NSItemProvider(object: file as NSURL)
        } catch {
            showExportError(error)
            return nil
        }
    }

    private func showExportError(_ error: Error) {
        showAlert(String(localized: "Export Failed"), ErrorText.describe(error))
    }

    // MARK: - Images (PLAN §6.4, §6.5, §12)

    /// Selects the image `offset` rows further down in the list, if there is one.
    func selectNeighborImage(_ offset: Int) {
        guard let entries = selectedProjectID.flatMap(project)?.sortedEntries,
              let i = entries.firstIndex(where: { $0.id == selectedImageID }),
              entries.indices.contains(i + offset) else { return }
        selectedImageID = entries[i + offset].id
    }

    func addImagesWithPanel(to id: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = String(localized: "Choose images to add.")
        guard panel.runModal() == .OK else { return }
        addImages(panel.urls, to: id)
    }

    func addImages(_ urls: [URL], to id: UUID) {
        guard !urls.isEmpty else { return }
        perform {
            _ = try store.addImages(urls, to: id, day: today)
            didChangeImages(of: id)
        }
    }

    // MARK: - Drag and drop (PLAN §12)

    /// More than this many items ask for confirmation first, in case the wrong folder was dropped.
    static let dropConfirmationThreshold = 5

    func handleDrop(_ urls: [URL], on target: DropTarget) {
        // Dragged from the sidebar and dropped in the window again: nothing to import.
        let urls = urls.filter { $0.isFileURL && !ExportStaging.contains($0) }
        guard !urls.isEmpty else { return }
        Task {
            let scan = await Task.detached(priority: .userInitiated) { ImageScan.scan(urls) }.value
            switch target {
            case .newProjects: dropAsProjects(scan)
            case .project(let id): dropIntoProject(scan, id: id, droppedSingleFile: urls.count == 1 && !scan.containsFolder)
            }
        }
    }

    private func dropAsProjects(_ scan: ImageScan) {
        if scan.isEmpty {
            showAlert(String(localized: "No Images Found"), String(localized: "The dropped items contain no images."))
            return
        }
        // A lone single image is fine: it starts a new wallpaper.
        if scan.wallpapers.isEmpty, scan.single.count == 1 {
            let url = scan.single[0]
            warnAboutTakenNames([url]) { [weak self] _ in self?.createProject(fromImage: url) }
            return
        }
        guard scan.single.isEmpty else {
            showAlert(String(localized: "Only Dynamic Wallpapers"),
                      String(localized: "The dropped items include \(scan.single.count) single images. The wallpaper list takes finished dynamic wallpapers; each becomes its own wallpaper. Drag single images into an open wallpaper on the right."))
            return
        }
        let files = scan.wallpapers
        let importFiles: @MainActor ([URL]) -> Void = { [weak self] in self?.importWallpapers($0) }
        let hasTakenNames = !Importer.filesWithTakenNames(files, existing: projects.map(\.name)).isEmpty
        // One question is enough: the one about names also says how many files there are.
        if files.count > Self.dropConfirmationThreshold, !hasTakenNames {
            confirmation = ConfirmationInfo(
                title: String(localized: "Import \(files.count) dynamic wallpapers?"),
                message: Self.nameList(files) + "\n\n" + String(localized: "Each becomes its own wallpaper."),
                confirmTitle: String(localized: "Import"), action: { importFiles(files) })
        } else {
            warnAboutTakenNames(files, importing: importFiles)
        }
    }

    private func createProject(fromImage url: URL) {
        perform {
            let project = try store.createEmpty(name: Importer.name(for: url))
            _ = try store.addImages([url], to: project.id, day: today)
            reloadProjects()
            selection = [.project(project.id)]
            didChangeImages(of: project.id)
        }
    }

    private func dropIntoProject(_ scan: ImageScan, id: UUID, droppedSingleFile: Bool) {
        // Exported wallpapers can only be meant as wallpapers of their own.
        if !scan.bundles.isEmpty, scan.dynamic.isEmpty, scan.single.isEmpty {
            dropAsProjects(scan)
            return
        }
        guard let project = project(id) else { return }
        // A single dynamic wallpaper: offer to take its images apart instead of refusing.
        if droppedSingleFile, scan.dynamic.count == 1, scan.single.isEmpty {
            let url = scan.dynamic[0]
            let count = (try? HEICReader(url: url))?.imageCount ?? 0
            confirmation = ConfirmationInfo(
                title: String(localized: "“\(url.lastPathComponent)” is a dynamic wallpaper"),
                message: String(localized: "Add its \(count) images to “\(project.name)” as single images? Each keeps its time of day from the file."),
                confirmTitle: String(localized: "Add Images"),
                action: { [weak self] in self?.extractImages(from: url, into: id) })
            return
        }
        guard scan.wallpapers.isEmpty else {
            showAlert(String(localized: "Dynamic Wallpapers Included"),
                      String(localized: "The dropped items include \(scan.wallpapers.count) dynamic wallpapers. Only single images can be added here. Drag dynamic wallpapers into the wallpaper list on the left to import each as its own wallpaper."))
            return
        }
        guard !scan.single.isEmpty else {
            showAlert(String(localized: "No Images Found"), String(localized: "The dropped items contain no images."))
            return
        }
        let files = scan.single
        let run: @MainActor () -> Void = { [weak self] in self?.addImages(files, to: id) }
        if files.count > Self.dropConfirmationThreshold {
            confirmation = ConfirmationInfo(
                title: String(localized: "Add \(files.count) images to “\(project.name)”?"),
                message: Self.nameList(files),
                confirmTitle: String(localized: "Add Images"), action: run)
        } else {
            run()
        }
    }

    private func importWallpapers(_ files: [URL]) {
        var failures: [String] = []
        var approximate: [String] = []
        var last: UUID?
        for url in files {
            do {
                let (project, isApproximate) = try addToStore(url)
                last = project.id
                if isApproximate { approximate.append(url.lastPathComponent) }
                if settings.activeProjectID == nil, project.isActivatable { settings.activeProjectID = project.id; saveSettings(); requestUpdate(force: true) }
            } catch {
                failures.append("\(url.lastPathComponent): \(ErrorText.describe(error))")
            }
        }
        reloadProjects()
        if let last { selection = [.project(last)] }
        if !failures.isEmpty {
            showAlert(String(localized: "Some Files Were Not Imported"), failures.joined(separator: "\n"))
        } else if !approximate.isEmpty {
            showAlert(String(localized: "Check the Times"),
                      String(localized: "The metadata of these files does not describe a real sun path. The images were placed approximately:") + "\n" + approximate.joined(separator: "\n"))
        }
    }

    private func extractImages(from url: URL, into id: UUID) {
        perform {
            _ = try store.extractImages(from: url, into: id, day: today)
            didChangeImages(of: id)
        }
    }

    /// Up to five names, then "and N more".
    private static func nameList(_ urls: [URL]) -> String {
        nameList(urls.map(\.lastPathComponent))
    }

    private static func nameList(_ names: [String]) -> String {
        let shown = names.prefix(5).joined(separator: "\n")
        let rest = names.count - 5
        return rest > 0 ? shown + "\n" + String(localized: "and \(rest) more") : shown
    }

    func replaceImageWithPanel(_ entryID: UUID, in id: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform {
            _ = try store.replaceImage(of: entryID, with: url, in: id)
            didChangeImages(of: id)
        }
    }

    func removeEntry(_ entryID: UUID, from id: UUID) {
        perform {
            _ = try store.removeEntry(entryID, from: id)
            reloadProjects()
            if settings.activeProjectID == id { requestUpdate(force: true) }
        }
    }

    func setLight(_ entryID: UUID, in id: UUID) {
        perform {
            _ = try store.update(id) { $0.lightEntryID = entryID }
            didChangeMetadata(of: id)
        }
    }

    func setDark(_ entryID: UUID, in id: UUID) {
        perform {
            _ = try store.update(id) { $0.darkEntryID = entryID }
            didChangeMetadata(of: id)
        }
    }

    /// Sets the wall-clock time at which an image appears today (PLAN §6.4).
    /// Sets the phase so the entry shows at this wall-clock time on `day` (default: today).
    func setTime(hour: Int, minute: Int, for entryID: UUID, in id: UUID, on day: SolarDay? = nil) {
        guard let day = day ?? today, let project = project(id) else { return }
        guard let instant = day.instant(hour: hour, minute: minute) else {
            showAlert(String(localized: "Time Not Available"), ErrorText.describe(PhaseRules.EditError.outsideDay))
            return
        }
        do {
            let phase = try PhaseRules.phase(for: instant, entryID: entryID, in: project, on: day)
            perform {
                _ = try store.update(id) { p in
                    if let i = p.entries.firstIndex(where: { $0.id == entryID }) { p.entries[i].phase = phase }
                }
                didChangeMetadata(of: id)
            }
        } catch {
            showAlert(String(localized: "Time Not Available"), ErrorText.describe(error))
        }
    }

    // MARK: - Reset to default (PLAN §6.6)

    private func importStandard(of project: WallpaperProject) -> ImportStandard? {
        if let known = importStandards[project.id] { return known }
        let standard = try? store.importStandard(of: project)
        importStandards[project.id] = standard
        return standard
    }

    /// Whether the wallpaper has changes that can be taken back.
    func canReset(_ project: WallpaperProject) -> Bool {
        importStandard(of: project).map { $0.reset(project) != project } ?? false
    }

    /// Whether the image came with the import and has been changed since.
    func canReset(_ entryID: UUID, in project: WallpaperProject) -> Bool {
        importStandard(of: project).map { $0.reset(entryID, in: project) != project } ?? false
    }

    func askToReset(_ project: WallpaperProject) {
        let id = project.id
        confirmation = ConfirmationInfo(
            title: String(localized: "Reset “\(project.name)” to its default?"),
            message: project.importedFrom == nil
                ? String(localized: "The images for light and dark mode are chosen automatically again. The images and their times stay as they are.")
                : String(localized: "Times, replaced images and the choice for light and dark mode go back to the imported file. Deleted images do not come back; images you added stay as they are."),
            confirmTitle: String(localized: "Reset"),
            action: { [weak self] in self?.reset(nil, in: id) })
    }

    /// Takes back the changes to one image, or to the whole wallpaper if `entryID` is `nil`.
    func reset(_ entryID: UUID?, in id: UUID) {
        do {
            let project = try store.resetToStandard(entryID, in: id, day: today)
            // Usually nothing needs to be built, so the change shows at once.
            if project.masterIsCurrent { didChangeMetadata(of: id) } else { didChangeImages(of: id) }
        } catch {
            showAlert(String(localized: "Cannot Reset"), ErrorText.describe(error))
        }
    }

    private func didChangeMetadata(of id: UUID) {
        reloadProjects()
        if settings.activeProjectID == id { requestUpdate(force: true) }
    }

    // MARK: - Copying settings (PLAN §6.7)

    func canCopySettings(_ ids: [UUID]) -> Bool {
        ids.count == 1 && project(ids[0])?.entries.isEmpty == false
    }

    func copySettings(of id: UUID) {
        guard let project = project(id), !project.entries.isEmpty else { return }
        copiedSettings = (project.name, WallpaperSettings(of: project))
    }

    /// Whether pasting would change something.
    func canPasteSettings(into ids: [UUID]) -> Bool {
        guard let copied = copiedSettings?.settings else { return false }
        let day = today
        return ids.compactMap(project).contains { copied.applied(to: $0, day: day) != $0 }
    }

    /// Pastes the copied settings. Asks first, because the times set there are lost, and warns
    /// about wallpapers with a different number of images.
    func askToPasteSettings(into ids: [UUID]) {
        guard let (name, copied) = copiedSettings else { return }
        let day = today
        let targets = projects.filter { ids.contains($0.id) && copied.applied(to: $0, day: day) != $0 }
        guard let first = targets.first else { return }
        let fewer = targets.filter { $0.entries.count < copied.imageCount }
        let more = targets.filter { $0.entries.count > copied.imageCount }

        func list(_ projects: [WallpaperProject]) -> String {
            Self.nameList(projects.map { "\($0.name) (\($0.entries.count))" })
        }
        var message = [String(localized: "The times of the images and the choice for light and dark mode are taken from “\(name)” and replace the current ones.")]
        if !fewer.isEmpty {
            message.append(String(localized: "Fewer images than “\(name)” (\(copied.imageCount)). The times left over at the end are not used:") + "\n" + list(fewer))
        }
        if !more.isEmpty {
            message.append(String(localized: "More images than “\(name)” (\(copied.imageCount)). The images left over at the end keep their times. If they would come too early, they move back:") + "\n" + list(more))
        }
        let targetIDs = targets.map(\.id)
        confirmation = ConfirmationInfo(
            title: targets.count == 1
                ? String(localized: "Paste settings into “\(first.name)”?")
                : String(localized: "Paste settings into \(targets.count) wallpapers?"),
            message: message.joined(separator: "\n\n"),
            confirmTitle: fewer.isEmpty && more.isEmpty ? String(localized: "Paste") : String(localized: "Paste Anyway"),
            action: { [weak self] in self?.paste(copied, into: targetIDs, day: day) })
    }

    private func paste(_ copied: WallpaperSettings, into ids: [UUID], day: SolarDay?) {
        perform {
            // Also if one fails: those before it have changed.
            defer {
                reloadProjects()
                if let active = settings.activeProjectID, ids.contains(active) { requestUpdate(force: true) }
            }
            for id in ids {
                _ = try store.update(id) { $0 = copied.applied(to: $0, day: day) }
            }
        }
    }

    /// Rebuilds the master shortly after image changes, so it is ready when needed.
    private func didChangeImages(of id: UUID) {
        reloadProjects()
        rebuildTasks[id]?.cancel()
        rebuildTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            rebuildTasks[id] = nil
            guard self.project(id)?.masterIsCurrent == false, self.project(id)?.entries.isEmpty == false else { return }
            _ = await rebuild(id)
            if settings.activeProjectID == id { requestUpdate(force: true) }
        }
    }

    /// Re-encodes the master in the background with progress (PLAN §8.1). Only the encoding runs
    /// in the background; the project is read and saved here, like every edit, so edits made
    /// meanwhile are kept. If they changed the images, the build starts over.
    private func rebuild(_ id: UUID) async -> WallpaperProject? {
        guard buildProgress[id] == nil else { return nil }
        defer { buildProgress[id] = nil }
        let store = self.store
        do {
            while true {
                let project = try store.load(id)
                if project.masterIsCurrent { return project }
                // All images deleted meanwhile: nothing left to build.
                if project.entries.isEmpty { return nil }
                buildProgress[id] = 0
                let result = await Task.detached(priority: .userInitiated) { [weak self] in
                    try store.encodeMaster(for: project) { done, total in
                        let fraction = Double(done) / Double(max(total, 1))
                        Task { @MainActor in
                            // Not after the end: the build would seem to run forever.
                            if self?.buildProgress[id] != nil { self?.buildProgress[id] = fraction }
                        }
                    }
                }.result
                // Deleted meanwhile.
                guard self.project(id) != nil else { return nil }
                _ = try store.finishBuild(of: project, result)
                reloadProjects()
            }
        } catch {
            lastError = ErrorText.describe(error)
            return nil
        }
    }

    // MARK: - Helpers

    func thumbnailURL(for entry: ImageEntry, in projectID: UUID) async -> URL? {
        let store = self.store
        return await Task.detached(priority: .utility) { store.thumbnail(for: entry, in: projectID) }.value
    }

    func showAlert(_ title: String, _ message: String) {
        alert = AlertInfo(title: title, message: message)
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            showAlert(String(localized: "Something Went Wrong"), ErrorText.describe(error))
        }
    }

    private func saveSettings() {
        try? store.saveSettings(settings)
    }
}
