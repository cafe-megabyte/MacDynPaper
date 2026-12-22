import AppKit
import Observation
import Sparkle

/// Updates from GitHub through Sparkle (PLAN §18).
///
/// Sparkle's own windows do the talking. This class fits them into an app without a Dock icon: it
/// says when the app has to be visible, and it installs automatic updates while no window is open.
@MainActor
@Observable
final class AppUpdater: NSObject {
    private(set) var lastCheck: Date?
    private(set) var checksAutomatically = false
    private(set) var installsAutomatically = false

    /// Sparkle has an update on screen, so the app needs a Dock icon.
    @ObservationIgnored private(set) var isShowingUpdate = false
    @ObservationIgnored var onShowingUpdateChange: (() -> Void)?
    /// Whether the app may quit now to install an update nobody has to confirm.
    @ObservationIgnored var canInstallSilently: (() -> Bool)?
    /// Whether the app's window is open, so that it opens again after the update.
    @ObservationIgnored var isWindowOpen: (() -> Bool)?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var installNow: (() -> Void)?
    @ObservationIgnored private var installTask: Task<Void, Never>?

    /// Builds without the public key can't verify updates, so they have no updater.
    static let isAvailable = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?.isEmpty == false

    func start() {
        guard Self.isAvailable, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        // Otherwise requests carry the languages of the Mac.
        controller.updater.httpHeaders = ["Accept-Language": "en"]
        controller.startUpdater()
        // Sparkle's own windows change these settings too.
        let updater = controller.updater
        observations = [
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
            updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
        ]
        refresh()
    }

    private func refresh() {
        guard let updater = controller?.updater else { return }
        lastCheck = updater.lastUpdateCheckDate
        checksAutomatically = updater.automaticallyChecksForUpdates
        installsAutomatically = updater.automaticallyDownloadsUpdates
    }

    // MARK: - Settings and actions

    func setChecksAutomatically(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
        refresh()
    }

    func setInstallsAutomatically(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
        refresh()
    }

    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    /// Checks now, or brings the update that is already on screen to the front.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    // MARK: - Automatic installation

    /// Installs a downloaded update as soon as nothing would be interrupted. The app runs for
    /// weeks, so waiting for the user to quit it would mean never.
    func installPendingUpdateWhenIdle() {
        guard installNow != nil, installTask == nil else { return }
        installTask = Task { [weak self] in
            defer { self?.installTask = nil }
            // Ends when the window is open; closing it calls this method again.
            while let self, self.isWindowOpen?() == false {
                if self.canInstallSilently?() ?? true {
                    self.installNow?()
                    return
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    // MARK: - Staying invisible after an update

    private static let silentRelaunchKey = "SilentRelaunchDate"

    /// Whether this launch follows an update that was installed while no window was open.
    /// Answers once; a mark older than a few minutes belongs to a relaunch that never happened.
    static func consumeSilentRelaunch() -> Bool {
        let defaults = UserDefaults.standard
        guard let date = defaults.object(forKey: silentRelaunchKey) as? Date else { return false }
        defaults.removeObject(forKey: silentRelaunchKey)
        return abs(date.timeIntervalSinceNow) < 300
    }

    private func setShowingUpdate(_ showing: Bool) {
        guard isShowingUpdate != showing else { return }
        isShowingUpdate = showing
        onShowingUpdateChange?()
    }
}

// Sparkle calls its delegates on the main thread.

extension AppUpdater: @MainActor SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        refresh()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        refresh()
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        installNow = immediateInstallHandler
        installPendingUpdateWhenIdle()
        return true
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        if isWindowOpen?() == false {
            UserDefaults.standard.set(Date(), forKey: Self.silentRelaunchKey)
        }
    }
}

extension AppUpdater: @MainActor SPUStandardUserDriverDelegate {
    /// An update found in the background waits behind other windows; the Dock icon points to it.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        setShowingUpdate(true)
        if !state.userInitiated { NSApp.dockTile.badgeLabel = "1" }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        NSApp.dockTile.badgeLabel = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        NSApp.dockTile.badgeLabel = nil
        setShowingUpdate(false)
    }
}
