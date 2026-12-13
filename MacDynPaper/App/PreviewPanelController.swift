import AppKit
import SwiftUI

/// The floating window with the large view of one image (PLAN §12). It stays where the user put
/// it and shows whichever image is selected in the list, so images can be compared in place.
@MainActor
final class PreviewPanelController: NSWindowController, NSWindowDelegate {
    private let model: AppModel
    private static let frameName = "PreviewPanel"

    init(model: AppModel) {
        self.model = model
        let hosting = NSHostingController(rootView: PreviewView().environment(model))
        // The user sets the size, not the image.
        hosting.sizingOptions = []
        let panel = PreviewPanel(contentViewController: hosting)
        panel.styleMask = [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel]
        panel.title = String(localized: "Preview")
        panel.isFloatingPanel = true
        // Clicking the panel leaves the keyboard with the list.
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 320, height: 220)
        panel.setContentSize(NSSize(width: 800, height: 450 + PreviewView.captionHeight))
        super.init(window: panel)
        panel.delegate = self
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the panel where it was last, the first time beside `main` if there is room.
    func show(beside main: NSWindow?) {
        guard let window else { return }
        if window.frameAutosaveName.isEmpty {
            if !window.setFrameUsingName(Self.frameName) { place(window, beside: main) }
            window.setFrameAutosaveName(Self.frameName)
        }
        window.orderFront(nil)
    }

    func hide() { window?.orderOut(nil) }

    func windowWillClose(_ notification: Notification) { model.isPreviewOpen = false }

    private func place(_ window: NSWindow, beside main: NSWindow?) {
        guard let main, let screen = (main.screen ?? .main)?.visibleFrame else { return window.center() }
        let gap: CGFloat = 12
        let size = window.frame.size
        var origin = NSPoint(x: main.frame.minX - gap - size.width, y: main.frame.maxY - size.height)
        if origin.x < screen.minX { origin.x = main.frame.maxX + gap }
        if origin.x + size.width > screen.maxX { return window.center() }
        origin.y = min(max(origin.y, screen.minY), screen.maxY - size.height)
        window.setFrameOrigin(origin)
    }

    /// The list's keys, in case the panel has the keyboard after all.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.specialKey {
        case .upArrow?: model.selectNeighborImage(-1)
        case .downArrow?: model.selectNeighborImage(1)
        default:
            guard event.charactersIgnoringModifiers == " " else { return false }
            model.isPreviewOpen = false
        }
        return true
    }
}

private final class PreviewPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    /// Escape.
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
