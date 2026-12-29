import Foundation

public struct PixelSize: Codable, Hashable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var description: String { "\(width) × \(height)" }
}

public struct ImageEntry: Codable, Identifiable, Hashable, Sendable {
    public enum Source: Codable, Hashable, Sendable {
        /// Image index in `Source/imported.heic`.
        case imported(index: Int)
        /// File name in `Images/`, byte-identical to the file the user added.
        case file(name: String)
        /// Image `index` of a multi-image file in `Images/` (images extracted from a dynamic
        /// wallpaper dropped onto a project, PLAN §12).
        case fileImage(name: String, index: Int)
    }

    public var id: UUID
    public var source: Source
    /// Image index in `Build/master.heic`; `nil` until the master has been built with this entry.
    public var masterIndex: Int?
    public var phase: SolarPhase
    /// How the imported file itself timed this image; `nil` for images added later.
    public var original: OriginalTiming?
    /// Set when an imported image is replaced: its index in `Source/imported.heic`, so that the
    /// replacement can be undone (``ImportStandard``).
    public var importedIndex: Int?

    public init(id: UUID = UUID(), source: Source, masterIndex: Int? = nil, phase: SolarPhase,
                original: OriginalTiming? = nil) {
        self.id = id
        self.source = source
        self.masterIndex = masterIndex
        self.phase = phase
        self.original = original
    }
}

public struct WallpaperProject: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Canonical output size, set by the first image ever added and fixed afterwards.
    public var pixelSize: PixelSize?
    /// Order has no meaning; use ``sortedEntries`` for display.
    public var entries: [ImageEntry]
    public var lightEntryID: UUID?
    public var darkEntryID: UUID?
    public var importedFrom: String?
    /// Marked with a star in the sidebar; `nil` (not stored) means no.
    public var favoriteStored: Bool?
    public var isFavorite: Bool {
        get { favoriteStored ?? false }
        set { favoriteStored = newValue ? true : nil }
    }
    /// The part an iPhone shows; `nil` (not stored) means the middle. Chosen in the iOS app, unused on
    /// the Mac. Versions up to 1.0.6 ignore it, but lose it when they save the project.
    public var phoneCrop: ImageCrop?
    /// `false` when `Build/master.heic` must be rebuilt before it can be used.
    public var masterIsCurrent: Bool
    /// Increments on every change that affects the generated wallpaper.
    public var revision: Int

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
        self.entries = []
        self.masterIsCurrent = false
        self.revision = 0
    }

    /// Minimum number of images for a project to be activated (PLAN §10).
    public static let minimumImageCount = 2

    public var isActivatable: Bool { entries.count >= Self.minimumImageCount }

    public var sortedEntries: [ImageEntry] { entries.sorted { $0.phase < $1.phase } }

    public func entry(_ id: UUID) -> ImageEntry? { entries.first { $0.id == id } }

    /// The explicit light-mode entry, or the entry closest to noon.
    public var effectiveLightEntry: ImageEntry? {
        if let id = lightEntryID, let e = entry(id) { return e }
        return entries.min { abs($0.phase.dayKey - 1) < abs($1.phase.dayKey - 1) }
    }

    /// The explicit dark-mode entry, or the entry closest to midnight.
    public var effectiveDarkEntry: ImageEntry? {
        if let id = darkEntryID, let e = entry(id) { return e }
        func distance(_ e: ImageEntry) -> Double { min(e.phase.dayKey, 2 - e.phase.dayKey) }
        return entries.min { distance($0) < distance($1) }
    }
}
