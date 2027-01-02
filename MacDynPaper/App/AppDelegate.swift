import AppKit
import MacDynPaperKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = AppModel()
    let updater = AppUpdater()
    private var windowController: MainWindowController?
    private var previewController: PreviewPanelController?
    private var launchedAsLoginItem = false
    private var hasLaunched = false
    /// Files whose opening launched the app.
    private var filesToOpen: [URL] = []

    // MARK: - Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The launch Apple event is only available during launch.
        launchedAsLoginItem = LaunchDetector.launchedAsLoginItem()
        NSApp.mainMenu = MainMenu.make()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let afterSilentUpdate = AppUpdater.consumeSilentRelaunch()
        let firstLaunch = !model.settings.hasLaunchedBefore
        model.start()
        if firstLaunch {
            model.markLaunched()
            LoginItem.registerOnFirstLaunch()
        }
        hasLaunched = true
        if !filesToOpen.isEmpty {
            open(filesToOpen)
            filesToOpen = []
        } else if firstLaunch || !(launchedAsLoginItem || afterSilentUpdate) {
            showWindow(nil)
        }
        startUpdater()
    }

    private func startUpdater() {
        updater.isWindowOpen = { [weak self] in self?.isWindowOpen ?? false }
        updater.canInstallSilently = { [weak self] in self?.model.buildProgress.isEmpty ?? true }
        updater.onShowingUpdateChange = { [weak self] in self?.updateActivationPolicy() }
        updater.start()
    }

    /// Exported wallpapers double-clicked or dropped on the app's icon (PLAN §16). Files that launch
    /// the app arrive before `applicationDidFinishLaunching`.
    func application(_ application: NSApplication, open urls: [URL]) {
        if hasLaunched { open(urls) } else { filesToOpen += urls }
    }

    private func open(_ urls: [URL]) {
        showWindow(nil)
        model.handleDrop(urls, on: .newProjects)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The Dock icon of a waiting update leads to the update, not to the window.
        if updater.isShowingUpdate, !isWindowOpen { updater.checkForUpdates() } else { showWindow(nil) }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Window (PLAN §5: .regular while the window or an update is open, .accessory otherwise)

    /// Also true while the window is minimized.
    private var isWindowOpen = false

    private func updateActivationPolicy() {
        NSApp.setActivationPolicy(isWindowOpen || updater.isShowingUpdate ? .regular : .accessory)
    }

    @objc func showWindow(_ sender: Any?) {
        if windowController == nil {
            windowController = MainWindowController(model: model, updater: updater)
            windowController?.window?.delegate = self
            model.onPreviewChange = { [weak self] in self?.showPreview($0) }
        }
        isWindowOpen = true
        updateActivationPolicy()
        windowController?.showWindow(nil)
        windowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // Later, so that questions about opened files come first.
        Task { model.offerCacheAccess() }
    }

    private func showPreview(_ show: Bool) {
        guard show else { previewController?.hide(); return }
        let controller = previewController ?? PreviewPanelController(model: model)
        previewController = controller
        controller.show(beside: windowController?.window)
    }

    func windowWillClose(_ notification: Notification) {
        model.isPreviewOpen = false
        isWindowOpen = false
        updateActivationPolicy()
        updater.installPendingUpdateWhenIdle()
    }

    // MARK: - Menu actions

    @objc func checkForUpdates(_ sender: Any?) {
        updater.checkForUpdates()
    }

    @objc func newEmptyWallpaper(_ sender: Any?) {
        model.createEmptyProject()
    }

    @objc func importWallpaper(_ sender: Any?) {
        model.importWithPanel()
    }

    @objc func exportWallpapers(_ sender: Any?) {
        model.exportWithPanel(model.selectedProjectIDs)
    }

    @objc func addImages(_ sender: Any?) {
        if let id = model.selectedProjectID { model.addImagesWithPanel(to: id) }
    }

    @objc func copySettings(_ sender: Any?) {
        if let id = model.selectedProjectID { model.copySettings(of: id) }
    }

    @objc func pasteSettings(_ sender: Any?) {
        model.askToPasteSettings(into: model.selectedProjectIDs)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates(_:)) {
            return updater.canCheckForUpdates
        }
        if menuItem.action == #selector(addImages(_:)) {
            return model.selectedProjectID != nil
        }
        if menuItem.action == #selector(exportWallpapers(_:)) {
            return !model.exportable(model.selectedProjectIDs).isEmpty
        }
        if menuItem.action == #selector(copySettings(_:)) {
            return model.canCopySettings(model.selectedProjectIDs)
        }
        if menuItem.action == #selector(pasteSettings(_:)) {
            return model.canPasteSettings(into: model.selectedProjectIDs)
        }
        return true
    }
}
