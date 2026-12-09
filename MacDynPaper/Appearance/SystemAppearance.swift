import AppKit
import MacDynPaperKit

/// Reads and sets the system-wide light/dark mode (PLAN §15).
///
/// There is no public API to set it, so it goes through System Events
/// (`appearance preferences`), which needs the user's consent under
/// Privacy & Security › Automation.
enum SystemAppearance {
    struct Failure: Error {
        var code: Int
        var message: String
        /// The user denied MacDynPaper control of System Events.
        var isNotPermitted: Bool { code == -1743 || code == -1744 }
    }

    /// The mode the system shows now.
    static var current: AppearanceSchedule.Mode {
        globalValue("AppleInterfaceStyle") as? String == "Dark" ? .dark : .light
    }

    /// Whether macOS' own "Auto" appearance is on; it would switch back at its own times.
    static var switchesAutomatically: Bool {
        (globalValue("AppleInterfaceStyleSwitchesAutomatically") as? Bool) ?? false
    }

    /// Sets the system mode. Runs off the main thread: the first call may wait for the consent prompt.
    static func set(_ mode: AppearanceSchedule.Mode) async throws(Failure) {
        let result: Failure? = await withCheckedContinuation { continuation in
            queue.async {
                let source = """
                    tell application "System Events" to tell appearance preferences to set dark mode to \(mode == .dark)
                    """
                var info: NSDictionary?
                NSAppleScript(source: source)?.executeAndReturnError(&info)
                guard let info else { return continuation.resume(returning: nil) }
                continuation.resume(returning: Failure(
                    code: (info[NSAppleScript.errorNumber] as? Int) ?? 0,
                    message: (info[NSAppleScript.errorMessage] as? String) ?? ""))
            }
        }
        if let result { throw result }
    }

    /// Asks for permission to control System Events, showing macOS' consent prompt if the user
    /// has not decided yet. Returns `nil` when allowed. Off the main thread: the call waits for
    /// the prompt.
    static func requestPermission() async -> Failure? {
        await launchSystemEvents()
        return await withCheckedContinuation { continuation in
            queue.async {
                let target = NSAppleEventDescriptor(bundleIdentifier: systemEventsID)
                let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                continuation.resume(returning: status == noErr ? nil : Failure(code: Int(status), message: ""))
            }
        }
    }

    /// Whether permission was denied, without asking.
    static func isDenied() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let target = NSAppleEventDescriptor(bundleIdentifier: systemEventsID)
                let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
                continuation.resume(returning: status == OSStatus(errAEEventNotPermitted))
            }
        }
    }

    /// The permission check needs a running target; System Events quits itself when idle.
    private static func launchSystemEvents() async {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: systemEventsID).isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: systemEventsID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private static let systemEventsID = "com.apple.systemevents"

    static func openAppearanceSettings() {
        open("x-apple.systempreferences:com.apple.Appearance-Settings.extension")
    }

    static func openAutomationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    /// Posted by macOS whenever the appearance changes.
    static let didChangeNotification = Notification.Name("AppleInterfaceThemeChangedNotification")

    private static let queue = DispatchQueue(label: "MacDynPaper.SystemAppearance")

    private static func globalValue(_ key: String) -> Any? {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return CFPreferencesCopyAppValue(key as CFString, kCFPreferencesAnyApplication)
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
