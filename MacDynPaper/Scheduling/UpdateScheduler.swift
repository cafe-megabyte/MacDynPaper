import AppKit

/// Triggers for recomputing and re-applying the wallpaper (PLAN §10) and for switching
/// between light and dark mode (PLAN §15).
@MainActor
final class UpdateScheduler {
    private weak var model: AppModel?
    private var timer: Timer?
    private var appearanceTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(model: AppModel) {
        self.model = model
        let workspace = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default

        // Wake, clock and time-zone changes: catch up if the solar day changed.
        observe(workspace, NSWorkspace.didWakeNotification) {
            $0.requestUpdate(); $0.verifyWallpaperWhileSettling(); $0.updateAppearance(); $0.refreshWeather()
        }
        observe(center, .NSSystemClockDidChange) { $0.requestUpdate(); $0.updateAppearance() }
        observe(center, .NSSystemTimeZoneDidChange) { $0.requestUpdate(); $0.updateAppearance() }
        // Light/dark changed by anyone, including macOS' own "Auto": refresh the status shown.
        observe(DistributedNotificationCenter.default(), SystemAppearance.didChangeNotification) {
            $0.refreshSystemAppearance()
        }
        // Wallpapers are per Space: re-apply on every Space and screen change (PLAN §9).
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.reapplyCurrent() }
        observe(center, NSApplication.didChangeScreenParametersNotification) { $0.reapplyCurrent() }
    }

    /// Arms the daily timer. Timers do not fire during sleep; the wake trigger catches up.
    func schedule(at date: Date?) {
        timer?.invalidate()
        timer = date.map { makeTimer(at: $0, tolerance: 60) { $0.requestUpdate() } }
    }

    /// Arms the timer for the next light/dark switch. The wake trigger catches up after sleep.
    func scheduleAppearance(at date: Date?) {
        appearanceTimer?.invalidate()
        appearanceTimer = date.map { makeTimer(at: $0, tolerance: 5) { $0.updateAppearance() } }
    }

    private func makeTimer(at date: Date, tolerance: TimeInterval, _ action: @escaping @MainActor (AppModel) -> Void) -> Timer {
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let model = self?.model else { return }
                action(model)
            }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (AppModel) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let model = self?.model else { return }
                action(model)
            }
        }
        observers.append((center, token))
    }
}
