import AppKit

/// Triggers for recomputing and re-applying the wallpaper (PLAN §10).
@MainActor
final class UpdateScheduler {
    private weak var model: AppModel?
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(model: AppModel) {
        self.model = model
        let workspace = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default

        // Wake, clock and time-zone changes: catch up if the solar day changed.
        observe(workspace, NSWorkspace.didWakeNotification) { $0.requestUpdate() }
        observe(center, .NSSystemClockDidChange) { $0.requestUpdate() }
        observe(center, .NSSystemTimeZoneDidChange) { $0.requestUpdate() }
        // Wallpapers are per Space: re-apply on every Space and screen change (PLAN §9).
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.reapplyCurrent() }
        observe(center, NSApplication.didChangeScreenParametersNotification) { $0.reapplyCurrent() }
    }

    /// Arms the daily timer. Timers do not fire during sleep; the wake trigger catches up.
    func schedule(at date: Date?) {
        timer?.invalidate()
        timer = nil
        guard let date else { return }
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.model?.requestUpdate() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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
