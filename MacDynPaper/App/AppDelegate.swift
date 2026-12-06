import AppKit
import MacDynPaperKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model = AppModel()
    private var windowController: MainWindowController?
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
        }
        NSApp.setActivationPolicy(.regular)
        windowController?.showWindow(nil)
        windowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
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
        if case .project(let id) = model.selection { model.addImagesWithPanel(to: id) }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(addImages(_:)) {
            if case .project = model.selection { return true }
            return false
        }
        return true
    }
}
