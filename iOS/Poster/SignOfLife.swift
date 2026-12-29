import BackgroundTasks
import Guarded
import MacDynPaperKit

/// Tells the app that iDynPaper is the wallpaper, and asks iOS for background time in its place if the
/// app has stopped (``PosterPresence``). iOS then starts the app, not the poster.
@MainActor
enum SignOfLife {
    private static var isAsking = false
    /// What went wrong with ``register()``.
    private nonisolated(unsafe) static var registration: String?

    /// iOS throws an exception if a process asks without this. The handler is never called: iOS starts the
    /// app. Must happen while the poster starts.
    nonisolated static func register() {
        var isAccepted = false
        let exception = IDPGuarded {
            isAccepted = BGTaskScheduler.shared.register(forTaskWithIdentifier: AppRefresh.taskIdentifier, using: nil) {
                $0.setTaskCompleted(success: true)
            }
        }
        registration = exception ?? (isAccepted ? nil : "not registered")
    }

    static func give(_ presenter: WallpaperPresenter) {
        guard let store = PosterStore.shared() else { return }
        let now = Date()
        var presence = store.loadPresence() ?? PosterPresence(lastSeen: now)
        presence.seen(presenter.instance, at: now)
        do { try store.save(presence) } catch { presenter.note(.weather, note: "sign of life", error: "\(error)") }

        guard !isAsking, presence.shouldAsk(app: store.loadRefresh(), now: now),
              let settings = try? store.loadSettings(), settings.weather.source != .off else { return }
        isAsking = true
        // Counts as refused until it worked. If asking ever ended the poster, it would not try again for a day.
        presence.mayAsk = false
        presence.askedAt = now
        do { try store.save(presence) } catch { return }
        let date = WeatherSchedule.next(now: now, last: store.loadWeather()?.report.fetched, at: settings.coordinate)
        Task {
            let failure = await ask(for: date)
            isAsking = false
            var presence = store.loadPresence() ?? presence
            presence.mayAsk = failure == nil
            presence.askedAt = now
            presence.askedFor = failure == nil ? date : nil
            try? store.save(presence)
            presenter.note(.weather, note: "wallpaper asked for background time from \(date.formatted(date: .abbreviated, time: .shortened))", error: failure)
        }
    }

    /// iOS ends the wallpaper: usually because another one was set.
    static func end(_ presenter: WallpaperPresenter) {
        guard let store = PosterStore.shared(), var presence = store.loadPresence() else { return }
        presence.ended(presenter.instance)
        try? store.save(presence)
    }

    /// Not on the main thread, as Apple asks for.
    private nonisolated static func ask(for date: Date) async -> String? {
        let failure: String? = await withCheckedContinuation { continuation in
            let request = BGAppRefreshTaskRequest(identifier: AppRefresh.taskIdentifier)
            request.earliestBeginDate = date
            let exception = IDPGuarded {
                BGTaskScheduler.shared.submitTaskRequest(request) { error in
                    continuation.resume(returning: error.map { "\($0)" })
                }
            }
            if let exception { continuation.resume(returning: exception) }
        }
        return failure.map { [$0, registration.map { "registration: \($0)" }].compactMap { $0 }.joined(separator: " · ") }
    }
}
