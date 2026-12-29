import Foundation

/// Sign of life of the poster, written by the poster itself.
///
/// iOS does not tell an app which wallpaper is set. But it ends the poster when another one is set,
/// and while it is the wallpaper, something happens all the time: the screen goes on or an app
/// closes. Once it has ended, or without a sign for a few hours, the app stops loading
/// weather nobody sees and no longer asks for background time, so iOS does not start it any more.
/// When the poster is back, it asks in the app's place.
public struct PosterPresence: Codable, Hashable, Sendable {
    /// Without a sign for this long, the end went unnoticed or nobody uses the iPhone. Short, because
    /// stopping costs next to nothing: the last forecast stays in use (``PosterWeather/maximumAge``).
    public static let patience: TimeInterval = 3 * 3_600

    public var lastSeen: Date
    /// The instance on screen. When iOS replaces it, the new one may start before the old one ends.
    public var instance: String?
    /// That instance has ended and no other one has started.
    public var hasEnded: Bool?
    /// Whether iOS lets the poster ask for background time for the app; `nil` until it tried.
    public var mayAsk: Bool?
    /// When the poster asked last, successfully or not, and for what time.
    public var askedAt: Date?
    public var askedFor: Date?

    public init(lastSeen: Date) { self.lastSeen = lastSeen }

    public mutating func seen(_ instance: String, at now: Date) {
        lastSeen = now
        self.instance = instance
        hasEnded = nil
    }

    public mutating func ended(_ instance: String) {
        if instance == self.instance { hasEnded = true }
    }

    public func isShown(at now: Date) -> Bool { hasEnded != true && now.timeIntervalSince(lastSeen) < Self.patience }

    /// Whether the poster should ask now: once to find out if it may, and then whenever no request is waiting.
    public func shouldAsk(app: AppRefresh?, now: Date) -> Bool {
        guard let mayAsk, let askedAt else { return true }
        guard mayAsk else { return now.timeIntervalSince(askedAt) > 24 * 3_600 }
        let isWaiting = askedAt >= app?.ranAt ?? .distantPast
        guard let waiting = app?.askedFor ?? (isWaiting ? askedFor : nil) else { return true }
        // iOS lets requests wait for hours, but may also have lost this one.
        return now.timeIntervalSince(max(waiting, askedAt)) > 12 * 3_600
    }
}

/// What the app last did about its background time, written by the app.
public struct AppRefresh: Codable, Hashable, Sendable {
    /// Must be in `BGTaskSchedulerPermittedIdentifiers`.
    public static let taskIdentifier = "de.cafe-megabyte.MacDynPaper.iOS.weather"

    /// When the app decided whether to ask again.
    public var ranAt: Date
    /// The time it asked for; `nil` if it stopped or iOS refused.
    public var askedFor: Date?

    public init(ranAt: Date, askedFor: Date? = nil) {
        self.ranAt = ranAt
        self.askedFor = askedFor
    }

    /// The app only stops if the poster can start it again.
    public static func shouldAsk(_ presence: PosterPresence?, now: Date) -> Bool {
        guard let presence, presence.mayAsk == true else { return true }
        return presence.isShown(at: now)
    }
}
