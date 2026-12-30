import Foundation

/// One thing that happened in the poster, for the diagnosis in the app.
public struct PosterEvent: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The live poster, a still image for iOS, or the editor started.
        case started, snapshot, editor
        case screenOn, screenOff
        /// The next image became due while the wallpaper was visible.
        case overdue
        /// The next image is ready and will appear on time, even while iOS suspends the poster.
        case prepared
        /// An app or something else no longer covers, or now covers, the wallpaper.
        case uncovered, covered
        case ended
        /// iOS could not take a still image.
        case snapshotFailed
        /// iOS took and saved one.
        case snapshotDone
        /// The poster asked iOS for new ones.
        case stillRequested
        /// The first event of each process.
        case process
        /// Another wallpaper was chosen in the editor of iOS.
        case chosen
        /// The app loaded the weather, or could not.
        case weather
    }

    public var date: Date
    public var kind: Kind
    /// Tells apart the instances that run at the same time.
    public var instance: String
    /// The process ID. New ones in quick succession mean that iOS ends the poster all the time.
    public var process: Int32?

    /// Numbers of the images in the order of the day, from 1: on screen before the event, and due.
    public var shown: Int?
    public var due: Int?
    /// When the next image is due.
    public var next: Date?

    /// Whether the iPhone was locked; `nil` if unknown.
    public var locked: Bool?
    /// Screen off or Always-On display.
    public var dimmed: Bool?
    /// Why the data of the app could not be read.
    public var error: String?
    /// Technical details worth knowing, whatever they are.
    public var note: String?
    /// Reading and decoding the image.
    public var loadSeconds: Double?
    /// Memory in use, and what is left until iOS ends the process.
    public var memoryUsed: Int?
    public var memoryLeft: Int?

    public init(_ kind: Kind, instance: String, date: Date = Date()) {
        self.kind = kind
        self.instance = instance
        self.date = date
    }
}

/// The poster's log in the App Group. Every process of the poster has its own file, so nobody
/// ever writes to the file of another one.
public struct PosterLog: Sendable {
    public let directory: URL
    private let file: URL
    static let maximumFileSize: UInt64 = 1_000_000

    public init(store: PosterStore) {
        directory = store.root.appendingPathComponent("Log", isDirectory: true)
        file = directory.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).jsonl")
    }

    /// Adds a line. A log must never disturb the wallpaper, so errors are returned, not thrown.
    @discardableResult
    public func append(_ event: PosterEvent) -> (any Error)? {
        do {
            var line = try JSONEncoder().encode(event)
            line.append(UInt8(ascii: "\n"))
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                if try handle.seekToEnd() < Self.maximumFileSize { try handle.write(contentsOf: line) }
            } else {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                #if os(iOS)
                try line.write(to: file, options: .noFileProtection)
                #else
                try line.write(to: file)
                #endif
            }
            return nil
        } catch {
            return error
        }
    }

    // MARK: - For the app

    /// All events, oldest first. Lines that cannot be read are skipped.
    public func events() -> [PosterEvent] {
        let decoder = JSONDecoder()
        return files.flatMap { url -> [PosterEvent] in
            guard let data = try? Data(contentsOf: url) else { return [] }
            return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(PosterEvent.self, from: $0) }
        }.sorted { $0.date < $1.date }
    }

    public func clear(before date: Date = .distantFuture) {
        for url in files {
            let changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if changed ?? .distantPast < date { try? FileManager.default.removeItem(at: url) }
        }
    }

    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "jsonl" }
    }

    // MARK: - Lock state

    /// A file iOS makes unreadable while the iPhone is locked. That is how the poster finds out.
    private var lockProbe: URL { directory.appendingPathComponent("lock-probe") }

    /// Called by the app, which only runs unlocked.
    public func writeLockProbe() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try Data("unlocked".utf8).write(to: lockProbe, options: [.atomic, .completeFileProtection])
        #else
        try Data("unlocked".utf8).write(to: lockProbe, options: .atomic)
        #endif
    }

    public var isLocked: Bool? {
        guard FileManager.default.fileExists(atPath: lockProbe.path) else { return nil }
        return (try? Data(contentsOf: lockProbe)) == nil
    }
}

/// What the log says about the open questions of POSTERKIT.md §10.
public struct PosterReport: Sendable {
    /// Events at which the poster read the app's data successfully, and those that failed.
    public var reads = 0, failedReads = 0
    public var readsWhileLocked = 0, failedReadsWhileLocked = 0
    public var lastError: String?

    /// Still images iOS took of the poster.
    public var snapshotsSaved = 0, snapshotsFailed = 0

    public var largestMemory: Int?
    /// Use plus rest: what iOS allows.
    public var memoryLimit: Int?

    public init(_ events: [PosterEvent]) {
        for event in events {
            if event.kind == .snapshotFailed || event.kind == .weather {
                // Says nothing about the App Group.
            } else if let error = event.error {
                failedReads += 1
                if event.locked == true { failedReadsWhileLocked += 1 }
                lastError = error
            } else if event.due != nil {
                reads += 1
                if event.locked == true { readsWhileLocked += 1 }
            }
            switch event.kind {
            case .snapshotDone: snapshotsSaved += 1
            case .snapshotFailed: snapshotsFailed += 1
            default: break
            }
            if let used = event.memoryUsed {
                largestMemory = max(largestMemory ?? 0, used)
                if let left = event.memoryLeft, left > 0 { memoryLimit = max(memoryLimit ?? 0, used + left) }
            }
        }
    }
}
