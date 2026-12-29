import Foundation

/// Which wallpaper a lock screen shows: chosen in the editor of iOS and stored in the configuration
/// that iOS keeps for that lock screen.
enum Choice {
    private static let key = "wallpaper"

    /// The choice stored in `contents` of an environment; `nil` in the gallery and for lock screens without one.
    static func load(from environment: Any) -> UUID? {
        for name in ["contents", "sourceContents"] {
            guard let contents = value(name, of: environment as? NSObject),
                  contents.responds(to: #selector(UserInfoAccess.loadUserInfo)) else { continue }
            let info = try? unsafeBitCast(contents, to: UserInfoAccess.self).loadUserInfo()
            if let id = (info?[key] as? String).flatMap(UUID.init(uuidString:)) { return id }
        }
        return nil
    }

    /// Notices another choice while the lock screen is running. iOS then hands over a new `contents`
    /// object, and otherwise always the same one, so asking with every frame costs nothing.
    struct Tracker {
        private var contents: NSObject?
        private(set) var id: UUID?

        init(_ environment: Any) {
            contents = Choice.value("contents", of: environment as? NSObject)
            id = Choice.load(from: environment)
        }

        /// Whether `id` changed.
        mutating func update(_ environment: Any) -> Bool {
            let new = Choice.value("contents", of: environment as? NSObject)
            guard new !== contents else { return false }
            let before = id
            contents = new
            id = Choice.load(from: environment)
            return id != before
        }
    }

    /// Stores the look that is on screen in the configuration being edited. Returns what happened, for the log.
    static func save(from editor: NSObject) -> String {
        guard let look = value("currentLook", of: editor), let id = value("identifier", of: look) as? String else { return "no look" }
        guard let target = value("targetConfiguration", of: value("environment", of: editor)),
              target.responds(to: #selector(UserInfoAccess.setObject(_:forUserInfoKey:))) else { return "\(id), no configuration" }
        let saved = unsafeBitCast(target, to: UserInfoAccess.self).setObject(id as NSString, forUserInfoKey: key as NSString)
        return "\(id), \(saved ? "saved" : "refused")"
    }

    private static func value(_ key: String, of object: NSObject?) -> NSObject? {
        guard let object, object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key) as? NSObject
    }
}

/// Methods of `PRPosterConfiguration` and `PRMutablePosterConfiguration`. Only called after `responds(to:)`.
@objc private protocol UserInfoAccess {
    @objc(loadUserInfoWithError:) func loadUserInfo() throws -> NSDictionary
    @objc(setObject:forUserInfoKey:) func setObject(_ object: NSObject, forUserInfoKey key: NSString) -> Bool
}
