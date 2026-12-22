import AppKit
import SwiftUI

/// The single app window; its content is SwiftUI (PLAN §5, §12).
@MainActor
final class MainWindowController: NSWindowController {
    init(model: AppModel, updater: AppUpdater) {
        let hosting = NSHostingController(rootView: MainView().environment(model).environment(updater))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 860, height: 600))
        window.contentMinSize = NSSize(width: 720, height: 460)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("MainWindow")
        if !window.setFrameUsingName("MainWindow") { window.center() }
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
