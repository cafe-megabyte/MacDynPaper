import AppKit
import Darwin

/// Tells a launch as login item from a manual launch (PLAN §5, R7).
@MainActor
enum LaunchDetector {
    /// Launches within this time after the user session started count as login launches
    /// when the Apple event carries no flag.
    static let sessionStartWindow: TimeInterval = 120

    static func launchedAsLoginItem() -> Bool {
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            return true
        }
        if let sessionStart = dockStartTime(), Date().timeIntervalSince(sessionStart) < sessionStartWindow {
            return true
        }
        return false
    }

    /// The Dock starts with the user session, so its start time approximates the login time.
    private static func dockStartTime() -> Date? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, dock.processIdentifier]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }
}
