import AppKit
import MacDynPaperKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = AppModel()
    private var windowController: MainWindowController?
    private var previewController: PreviewPanelController?
    private var launchedAsLoginItem = false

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
        if firstLaunch || !launchedAsLoginItem {
            showWindow(nil)
        }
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

    @objc func addImages(_ sender: Any?) {
        if let id = model.selectedProjectID { model.addImagesWithPanel(to: id) }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(addImages(_:)) {
            return model.selectedProjectID != nil
        }
        return true
    }
}
