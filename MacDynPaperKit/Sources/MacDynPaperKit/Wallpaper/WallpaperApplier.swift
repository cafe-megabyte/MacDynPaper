import AppKit

/// Sets the wallpaper on all screens of the current Space (PLAN §9).
@MainActor
public enum WallpaperApplier {
    public static let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
        .allowClipping: true,
    ]

    public struct Failure: Sendable {
        public var screenName: String
        public var message: String
    }

    /// Applies `url` to every screen. Returns the screens that failed.
    @discardableResult
    public static func apply(_ url: URL) -> [Failure] {
        var failures: [Failure] = []
        for screen in NSScreen.screens {
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            } catch {
                failures.append(Failure(screenName: screen.localizedName, message: error.localizedDescription))
            }
        }
        return failures
    }

    /// Current wallpaper URL per screen.
    public static func currentURLs() -> [URL?] {
        NSScreen.screens.map { NSWorkspace.shared.desktopImageURL(for: $0) }
    }
}
