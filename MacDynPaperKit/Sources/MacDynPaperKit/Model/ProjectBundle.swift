import CoreGraphics
import Foundation

/// An exported wallpaper: a `.dynpaper` package (PLAN §16). It has the layout of a project folder
/// (PLAN §6) without `Build/`, which the importing Mac makes again.
///
/// Such files come from other Macs, so everything in them is checked before it is used.
public struct ProjectBundle: Sendable {
    public enum BundleError: Error, CustomStringConvertible {
        /// Damaged, or written by a newer version.
        case unreadable(String)

        public var description: String {
            switch self {
            case .unreadable(let name): "\(name) is not a readable wallpaper bundle"
            }
        }
    }

    public static let fileExtension = "dynpaper"
    /// Declared in the app's Info.plist. Independent of the bundle ID, which developers may change.
    public static let typeIdentifier = "de.cafe-megabyte.dynpaper"

    public let url: URL
    public let project: WallpaperProject

    public init(url: URL) throws {
        self.url = url
        guard Self.isRegularFile(url.appendingPathComponent("project.json")),
              let data = try? Data(contentsOf: url.appendingPathComponent("project.json")),
              let project = try? ProjectStore.decoder.decode(WallpaperProject.self, from: data),
              Self.isSane(project) else { throw BundleError.unreadable(url.lastPathComponent) }
        self.project = project
    }

    public static func isBundle(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == fileExtension
    }

    // MARK: - Names

    /// The name the wallpaper gets when it is imported: its own name, or the file's if the file
    /// was renamed.
    public var importName: String {
        let file = url.deletingPathExtension().lastPathComponent
        let isUnchanged = file == Self.fileName(for: project.name) || file == project.id.uuidString
        return isUnchanged && !project.name.isEmpty ? project.name : file
    }

    /// `name` as a file name without extension.
    public static func fileName(for name: String) -> String {
        // The Finder shows ":" as "/", so neither can be kept.
        var result = String(name.map { $0 == "/" || $0 == ":" || $0.isNewline ? "-" : $0 })
        if result.hasPrefix(".") { result = "-" + result.dropFirst() }
        // File names have at most 255 bytes; leave room for the extension and a number.
        while result.utf8.count > 230 { result.removeLast() }
        return result.isEmpty ? "-" : result
    }

    /// A file in `directory` that doesn't exist yet: "Name.dynpaper", "Name 2.dynpaper", …
    public static func unusedURL(for name: String, in directory: URL) -> URL {
        let base = fileName(for: name)
        var url = directory.appendingPathComponent("\(base).\(fileExtension)", isDirectory: true)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base) \(number).\(fileExtension)", isDirectory: true)
            number += 1
        }
        return url
    }

    // MARK: - Files

    static let importedSourcePath = "Source/imported.heic"

    /// Where the image of an entry is, relative to the project folder.
    static func sourcePath(of entry: ImageEntry) -> (path: String, index: Int) {
        switch entry.source {
        case .imported(let index): (importedSourcePath, index)
        case .file(let name): ("Images/\(name)", 0)
        case .fileImage(let name, let index): ("Images/\(name)", index)
        }
    }

    static func thumbnailPath(of entryID: UUID) -> String { "Thumbs/\(entryID.uuidString).jpg" }

    /// The image files a project needs, relative to its folder. The imported file is always one
    /// of them, even if none of its images is left: "Reset to Default" reads it (PLAN §6.6).
    static func sourcePaths(of project: WallpaperProject) -> [String] {
        var paths = Set(project.entries.map { sourcePath(of: $0).path })
        if project.importedFrom != nil { paths.insert(importedSourcePath) }
        return paths.sorted()
    }

    /// A decoded image, at most `maxPixelSize` on its longer side.
    public func image(for entry: ImageEntry, maxPixelSize: Int) -> CGImage? {
        let (path, index) = Self.sourcePath(of: entry)
        let file = url.appendingPathComponent(path)
        guard Self.isRegularFile(file) else { return nil }
        return (try? HEICReader(url: file))?.image(at: index, maxPixelSize: maxPixelSize)
    }

    /// The small image made by the exporting Mac, or a newly decoded one.
    public func thumbnail(for entry: ImageEntry) -> CGImage? {
        let file = url.appendingPathComponent(Self.thumbnailPath(of: entry.id))
        if Self.isRegularFile(file), let image = (try? HEICReader(url: file))?.image(at: 0, maxPixelSize: 320) { return image }
        return image(for: entry, maxPixelSize: 320)
    }

    // MARK: - Checks

    /// Symbolic links could point anywhere, also as the folder the file is in.
    static func isRegularFile(_ url: URL) -> Bool {
        let file = try? url.resourceValues(forKeys: [.isRegularFileKey])
        let folder = try? url.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey])
        return file?.isRegularFile == true && folder?.isSymbolicLink == false
    }

    /// Whether all values are ones the app itself could have written.
    private static func isSane(_ project: WallpaperProject) -> Bool {
        guard !project.entries.isEmpty, let size = project.pixelSize,
              (1 ... 32_768).contains(size.width), (1 ... 32_768).contains(size.height),
              Set(project.entries.map(\.id)).count == project.entries.count else { return false }
        return project.entries.allSatisfy { entry in
            (-90 ... 90).contains(entry.phase.level) && isSane(entry.original) && isSane(entry.source)
        }
    }

    private static func isSane(_ source: ImageEntry.Source) -> Bool {
        switch source {
        case .imported(let index): index >= 0
        case .file(let name): isPlainFileName(name)
        case .fileImage(let name, let index): isPlainFileName(name) && index >= 0
        }
    }

    private static func isPlainFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }

    /// Hand-made wallpapers may have odd positions, so only absurd numbers are refused.
    private static func isSane(_ original: OriginalTiming?) -> Bool {
        let limit = 100_000.0
        return switch original {
        case nil: true
        case .sun(let altitude, let azimuth): abs(altitude) < limit && abs(azimuth) < limit
        case .clock(let seconds): abs(seconds) < limit
        }
    }
}

extension ProjectStore {
    /// Writes a wallpaper as a `.dynpaper` bundle into `directory` and returns its URL. On the
    /// same volume the images are cloned, so this is quick and takes no space.
    public func exportBundle(of id: UUID, into directory: URL) throws -> URL {
        let original = try load(id)
        guard !original.entries.isEmpty else { throw StoreError.noImages }

        // What only matters on this Mac stays here.
        var project = original
        project.isFavorite = false
        project.revision = 0
        project.forgetMaster()

        let fm = FileManager.default
        let bundle = ProjectBundle.unusedURL(for: project.name, in: directory)
        do {
            for path in ["Images", "Source", "Thumbs"] {
                try fm.createDirectory(at: bundle.appendingPathComponent(path), withIntermediateDirectories: true)
            }
            for path in ProjectBundle.sourcePaths(of: project) {
                try Self.cloneWritable(folder(for: id).appendingPathComponent(path), to: bundle.appendingPathComponent(path))
            }
            // For the previews in the Finder. Missing ones are no reason to fail.
            for entry in project.entries {
                guard let thumbnail = thumbnail(for: entry, in: id) else { continue }
                try? fm.copyItem(at: thumbnail, to: bundle.appendingPathComponent(ProjectBundle.thumbnailPath(of: entry.id)))
            }
            try Self.encoder.encode(project).write(to: bundle.appendingPathComponent("project.json"))
        } catch {
            try? fm.removeItem(at: bundle)
            throw error
        }
        // Only decoration: without it, the thumbnail extension draws the icon.
        // Not on iOS: it takes seconds there, and sending the file loses the icon anyway.
        #if os(macOS)
        if let light = project.effectiveLightEntry.flatMap({ iconImage(for: $0, in: id) }),
           let dark = project.effectiveDarkEntry.flatMap({ iconImage(for: $0, in: id) }) {
            try? BundleIcon.set(light: light, dark: dark, size: project.pixelSize, on: bundle)
        }
        #endif
        return bundle
    }

    private func iconImage(for entry: ImageEntry, in id: UUID) -> CGImage? {
        let (url, index) = sourceURL(of: entry, in: id)
        return (try? HEICReader(url: url))?.image(at: index, maxPixelSize: BundleIcon.largestPixelSize)
    }

    /// Imports a `.dynpaper` bundle as a new wallpaper. The bundle is never modified, and only the
    /// files its manifest refers to are copied. If the images have to be encoded first, the
    /// returned project has `masterIsCurrent == false`.
    public func importBundle(from source: URL) throws -> WallpaperProject {
        let bundle = try ProjectBundle(url: source)
        let damaged = ProjectBundle.BundleError.unreadable(source.lastPathComponent)
        let paths = ProjectBundle.sourcePaths(of: bundle.project)
        guard paths.allSatisfy({ ProjectBundle.isRegularFile(source.appendingPathComponent($0)) }) else { throw damaged }

        var project = bundle.project
        // A new ID: the same wallpaper may be here already.
        project.id = UUID()
        project.name = bundle.importName
        project.isFavorite = false
        project.revision = 0
        project.forgetMaster()
        if let id = project.lightEntryID, project.entry(id) == nil { project.lightEntryID = nil }
        if let id = project.darkEntryID, project.entry(id) == nil { project.darkEntryID = nil }

        do {
            try save(project)
            var imageCounts: [String: Int] = [:]
            for path in paths {
                let copy = folder(for: project.id).appendingPathComponent(path)
                try Self.cloneWritable(source.appendingPathComponent(path), to: copy)
                imageCounts[path] = (try? HEICReader(url: copy))?.imageCount
            }
            for entry in project.entries {
                let (path, index) = ProjectBundle.sourcePath(of: entry)
                guard index < imageCounts[path] ?? 0 else { throw damaged }
            }
            try useImportedFileAsMaster(&project)
            try save(project)
        } catch {
            try? FileManager.default.removeItem(at: folder(for: project.id))
            throw error
        }
        return project
    }
}

private extension WallpaperProject {
    mutating func forgetMaster() {
        masterIsCurrent = false
        for i in entries.indices { entries[i].masterIndex = nil }
    }
}
