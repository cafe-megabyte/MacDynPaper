#if os(macOS)
import AppKit
import os

/// Sets the wallpaper on all screens of the current Space (PLAN §9).
@MainActor
public enum WallpaperApplier {
    public static let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
        .allowClipping: true,
    ]

    static let log = Logger(subsystem: "de.cafe-megabyte.MacDynPaper", category: "wallpaper")

    public struct Failure: Sendable {
        public var screenName: String
        public var message: String
    }

    /// Applies `url` to every screen. Returns the screens that failed.
    @discardableResult
    public static func apply(_ url: URL) -> [Failure] {
        var failures: [Failure] = []
        for screen in NSScreen.screens {
            let before = NSWorkspace.shared.desktopImageURL(for: screen)
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
                log.notice("set \(url.lastPathComponent, privacy: .public) on \(screen.localizedName, privacy: .public), was \(before?.path ?? "none", privacy: .public)")
            } catch {
                log.error("set \(url.lastPathComponent, privacy: .public) on \(screen.localizedName, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                failures.append(Failure(screenName: screen.localizedName, message: error.localizedDescription))
            }
        }
        if NSScreen.screens.isEmpty { log.error("no screens, \(url.lastPathComponent, privacy: .public) not set") }
        return failures
    }

    /// Re-applies `url` if a screen reports another wallpaper, for example because macOS put its
    /// own back after login, wake or a system update (PLAN §9). Returns whether it re-applied.
    @discardableResult
    public static func applyIfReplaced(_ url: URL) -> Bool {
        let path = canonicalPath(url)
        let others = NSScreen.screens.compactMap { screen -> String? in
            let current = NSWorkspace.shared.desktopImageURL(for: screen)
            guard current.map(canonicalPath) != path else { return nil }
            return "\(screen.localizedName): \(current?.path ?? "none")"
        }
        guard !others.isEmpty else { return false }
        log.notice("wallpaper replaced (\(others.joined(separator: ", "), privacy: .public)), re-applying")
        apply(url)
        return true
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Current wallpaper URL per screen.
    public static func currentURLs() -> [URL?] {
        NSScreen.screens.map { NSWorkspace.shared.desktopImageURL(for: $0) }
    }
}
#endif
