import AppKit
import MacDynPaperKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = AppModel()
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
        } else if firstLaunch || !launchedAsLoginItem {
            showWindow(nil)
        }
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
        showWindow(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Window (PLAN §5: .regular while the window is open, .accessory otherwise)

    @objc func showWindow(_ sender: Any?) {
        if windowController == nil {
            windowController = MainWindowController(model: model)
            windowController?.window?.delegate = self
            model.onPreviewChange = { [weak self] in self?.showPreview($0) }
        }
        NSApp.setActivationPolicy(.regular)
        windowController?.showWindow(nil)
        windowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func showPreview(_ show: Bool) {
        guard show else { previewController?.hide(); return }
        let controller = previewController ?? PreviewPanelController(model: model)
        previewController = controller
        controller.show(beside: windowController?.window)
    }

    func windowWillClose(_ notification: Notification) {
        model.isPreviewOpen = false
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - Menu actions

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
