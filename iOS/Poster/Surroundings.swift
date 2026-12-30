import PosterKit
import UIKit

/// What iOS tells the poster about the screen.
///
/// PosterKit is private, so every value is read with care: if a future version of iOS drops one, its
/// fallback applies instead of a crash.
struct Surroundings {
    /// Screen off or Always-On display.
    let isDimmed: Bool
    /// Something covers the wallpaper: iOS says so, or an app is open.
    let isCovered: Bool
    /// The lock screen is visible, not the home screen or the way there.
    let isLockScreen: Bool
    /// iOS only takes a still image of this instance.
    let isSnapshot: Bool
    /// Shown in the gallery, not as the wallpaper.
    let isPreview: Bool
    /// The raw values, for the log.
    let details: String

    init(_ environment: Any, renderer: PRRenderer) {
        let object = environment as? NSObject
        func value(_ key: String, _ getter: String? = nil) -> NSNumber? {
            guard let object, object.responds(to: NSSelectorFromString(getter ?? key)) else { return nil }
            return object.value(forKey: key) as? NSNumber
        }
        // `isLowLuminance` only comes with an Always-On display. Without one, `luminance` drops from 2 to 0.
        isDimmed = value("isLowLuminance")?.boolValue ?? false || value("luminance")?.intValue == 0
        isSnapshot = value("isSnapshot")?.boolValue ?? false
        isPreview = value("isPreview")?.boolValue ?? false
        isLockScreen = value("unlockProgress")?.doubleValue ?? 0 == 0
        isCovered = value("isWallpaperObscured")?.boolValue ?? false || Self.isAppInFront(of: renderer)
        details = ["isSnapshot", "isPreview", "isEditorPreview", "isFloatingViewSnapshot", "isLowLuminance", "isWallpaperObscured",
                   "backlightProgress", "luminance", "unlockProgress", "significantEventsCounter"]
            .compactMap { key in value(key).map { "\(key) \($0)" } }.joined(separator: ", ")
    }

    /// There is no official sign for an open app, but iOS then lowers the memory priority of our
    /// scene (POSTERKIT.md §4). Only a shortcut: nothing depends on it.
    private static func isAppInFront(of renderer: PRRenderer) -> Bool {
        func get(_ object: NSObject?, _ key: String) -> NSObject? {
            guard let object, object.responds(to: NSSelectorFromString(key)) else { return nil }
            return object.value(forKey: key) as? NSObject
        }
        let scene = renderer.backgroundView.window?.windowScene
        let mode = get(get(get(scene, "_FBSScene"), "settings"), "jetsamMode") as? NSNumber
        return (mode?.intValue ?? 0) != 0
    }
}
