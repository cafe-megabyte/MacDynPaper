import CoreGraphics
import Foundation

/// File-system storage for projects, settings and output files (PLAN §6).
///
/// Stateless apart from its root URL, so it can be used from any thread. Callers must not
/// mutate the same project concurrently.
public struct ProjectStore: Sendable {
    public enum StoreError: Error, CustomStringConvertible {
        case notFound(UUID)
        case noImages
        case unreadableImage(String)

        public var description: String {
            switch self {
            case .notFound(let id): "project \(id) not found"
            case .noImages: "no images"
            case .unreadableImage(let name): "\(name) is not a readable image"
            }
        }
    }

    public let root: URL

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacDynPaper", isDirectory: true)
    }

    public init(root: URL = ProjectStore.defaultRoot) {
        self.root = root
    }

    public var projectsDirectory: URL { root.appendingPathComponent("Projects", isDirectory: true) }
    public var outputDirectory: URL { root.appendingPathComponent("Output", isDirectory: true) }
    public var settingsURL: URL { root.appendingPathComponent("settings.json") }

    public func folder(for id: UUID) -> URL {
        projectsDirectory.appendingPathComponent("\(id.uuidString).dynpaper", isDirectory: true)
    }

    public func manifestURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("project.json") }
    public func masterURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("Build/master.heic") }
    public func importedSourceURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("Source/imported.heic") }
    public func imagesDirectory(for id: UUID) -> URL { folder(for: id).appendingPathComponent("Images", isDirectory: true) }
    public func thumbnailURL(for entryID: UUID, in projectID: UUID) -> URL {
        folder(for: projectID).appendingPathComponent("Thumbs/\(entryID.uuidString).jpg")
    }

    public func sourceURL(of entry: ImageEntry, in projectID: UUID) -> (url: URL, index: Int) {
        switch entry.source {
        case .imported(let index): (importedSourceURL(for: projectID), index)
        case .file(let name): (imagesDirectory(for: projectID).appendingPathComponent(name), 0)
        case .fileImage(let name, let index): (imagesDirectory(for: projectID).appendingPathComponent(name), index)
        }
    }

    // MARK: - Settings

    public func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? Self.decoder.decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Self.encoder.encode(settings).write(to: settingsURL, options: .atomic)
    }

    // MARK: - Projects

    public func listProjects() -> [WallpaperProject] {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: projectsDirectory, includingPropertiesForKeys: nil) else { return [] }
        return folders
            .filter { $0.pathExtension == "dynpaper" }
            .compactMap { try? Self.decoder.decode(WallpaperProject.self, from: Data(contentsOf: $0.appendingPathComponent("project.json"))) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func load(_ id: UUID) throws -> WallpaperProject {
        guard let data = try? Data(contentsOf: manifestURL(for: id)) else { throw StoreError.notFound(id) }
        return try Self.decoder.decode(WallpaperProject.self, from: data)
    }

    public func save(_ project: WallpaperProject) throws {
        let folder = folder(for: project.id)
        for sub in ["Build", "Images", "Source", "Thumbs"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        try Self.encoder.encode(project).write(to: manifestURL(for: project.id), options: .atomic)
    }

    public func createEmpty(name: String) throws -> WallpaperProject {
        let project = WallpaperProject(name: name)
        try save(project)
        return project
    }

    /// Moves the project folder to the Trash.
    public func delete(_ id: UUID) throws {
        try FileManager.default.trashItem(at: folder(for: id), resultingItemURL: nil)
    }

    public func duplicate(_ id: UUID, name: String) throws -> WallpaperProject {
        var project = try load(id)
        let oldFolder = folder(for: id)
        project.id = UUID()
        project.name = name
        project.isFavorite = false
        // `copyItem` clones on APFS, so this costs no space.
        try FileManager.default.copyItem(at: oldFolder, to: folder(for: project.id))
        try save(project)
        return project
    }

    // MARK: - Import

    /// Imports a dynamic wallpaper. The source is cloned (or copied) and never modified;
    /// the master is a clone of that copy, so nothing is re-encoded (PLAN §8.3).
    public func importWallpaper(from source: URL, name: String) throws -> (WallpaperProject, Importer.Result) {
        let reader = try HEICReader(url: source)
        guard let metadata = reader.desktopMetadata() else { throw Importer.ImportError.noDynamicMetadata }
        let result = try Importer.phases(for: metadata, imageCount: reader.imageCount)

        var project = WallpaperProject(name: name)
        project.importedFrom = source.lastPathComponent
        project.pixelSize = reader.pixelSize(at: 0)
        var lightID: UUID?, darkID: UUID?
        for item in result.items {
            let entry = ImageEntry(source: .imported(index: item.index), masterIndex: item.index, phase: item.phase,
                                   original: item.original)
            project.entries.append(entry)
            if item.index == result.appearance?.light, lightID == nil { lightID = entry.id }
            if item.index == result.appearance?.dark, darkID == nil { darkID = entry.id }
        }
        project.lightEntryID = lightID
        project.darkEntryID = darkID

        try save(project)
        do {
            try Self.cloneWritable(source, to: importedSourceURL(for: project.id))
            try Self.cloneWritable(importedSourceURL(for: project.id), to: masterURL(for: project.id))
            project.masterIsCurrent = true
            try save(project)
        } catch {
            try? FileManager.default.removeItem(at: folder(for: project.id))
            throw error
        }
        return (project, result)
    }

    // MARK: - Editing

    /// Copies images byte-identically into the project and places them per PLAN §6.5.
    public func addImages(_ urls: [URL], to id: UUID, day: SolarDay?) throws -> WallpaperProject {
        var project = try load(id)
        let readers = try urls.map { url -> (URL, HEICReader) in
            guard let reader = try? HEICReader(url: url) else { throw StoreError.unreadableImage(url.lastPathComponent) }
            return (url, reader)
        }
        guard !readers.isEmpty else { throw StoreError.noImages }
        let sorted = readers.sorted { $0.0.lastPathComponent.localizedStandardCompare($1.0.lastPathComponent) == .orderedAscending }
        let phases = PhaseRules.defaultPhases(count: sorted.count, existing: project.entries.map(\.phase), day: day)
        for ((url, reader), phase) in zip(sorted, phases) {
            if project.pixelSize == nil { project.pixelSize = reader.pixelSize(at: 0) }
            let name = try copyIntoImages(url, project: id)
            project.entries.append(ImageEntry(source: .file(name: name), phase: phase))
        }
        project.masterIsCurrent = false
        project.revision += 1
        try save(project)
        return project
    }

    /// Adds every image of a dynamic wallpaper as a single image (PLAN §12, drag and drop).
    /// The file is cloned once into `Images/`; each image keeps the phase it has in the file
    /// unless that is within ``PhaseRules/minimumSpacing`` of another image on `day`, in which
    /// case it goes into the largest gap. Images the metadata doesn't reference are placed
    /// like newly added ones.
    public func extractImages(from url: URL, into id: UUID, day: SolarDay?) throws -> WallpaperProject {
        var project = try load(id)
        let reader = try HEICReader(url: url)
        guard let metadata = reader.desktopMetadata() else { throw Importer.ImportError.noDynamicMetadata }
        let result = try Importer.phases(for: metadata, imageCount: reader.imageCount)
        let name = try copyIntoImages(url, project: id)
        if project.pixelSize == nil { project.pixelSize = reader.pixelSize(at: 0) }

        func collides(_ phase: SolarPhase) -> Bool {
            guard let day, let t = day.time(for: phase) else { return false }
            return project.entries.contains { other in
                guard let u = day.time(for: other.phase) else { return false }
                return abs(t.timeIntervalSince(u)) < PhaseRules.minimumSpacing
            }
        }
        func place(_ index: Int, preferred: SolarPhase?) {
            let phase = preferred.flatMap { collides($0) ? nil : $0 }
                ?? PhaseRules.defaultPhases(count: 1, existing: project.entries.map(\.phase), day: day)[0]
            project.entries.append(ImageEntry(source: .fileImage(name: name, index: index), phase: phase))
        }
        var seen = Set<Int>()
        for item in result.items where seen.insert(item.index).inserted {
            place(item.index, preferred: item.phase)
        }
        for index in 0 ..< reader.imageCount where !seen.contains(index) {
            place(index, preferred: nil)
        }
        project.masterIsCurrent = false
        project.revision += 1
        try save(project)
        return project
    }

    public func replaceImage(of entryID: UUID, with url: URL, in id: UUID) throws -> WallpaperProject {
        var project = try load(id)
        guard let i = project.entries.firstIndex(where: { $0.id == entryID }) else { throw StoreError.notFound(entryID) }
        guard (try? HEICReader(url: url)) != nil else { throw StoreError.unreadableImage(url.lastPathComponent) }
        let old = project.entries[i]
        let name = try copyIntoImages(url, project: id)
        removeFileIfUnused(old, in: project, id: id)
        if case .imported(let index) = old.source { project.entries[i].importedIndex = index }
        project.entries[i].source = .file(name: name)
        project.entries[i].masterIndex = nil
        try? FileManager.default.removeItem(at: thumbnailURL(for: entryID, in: id))
        project.masterIsCurrent = false
        project.revision += 1
        try save(project)
        return project
    }

    public func removeEntry(_ entryID: UUID, from id: UUID) throws -> WallpaperProject {
        var project = try load(id)
        guard let entry = project.entry(entryID) else { throw StoreError.notFound(entryID) }
        project.entries.removeAll { $0.id == entryID }
        removeFileIfUnused(entry, in: project, id: id)
        try? FileManager.default.removeItem(at: thumbnailURL(for: entryID, in: id))
        if project.lightEntryID == entryID { project.lightEntryID = nil }
        if project.darkEntryID == entryID { project.darkEntryID = nil }
        // Removing an image only drops its metadata point; the master stays usable.
        project.revision += 1
        try save(project)
        return project
    }

    public func update(_ id: UUID, _ change: (inout WallpaperProject) throws -> Void) throws -> WallpaperProject {
        var project = try load(id)
        try change(&project)
        project.revision += 1
        try save(project)
        return project
    }

    /// The state `project` had right after its import (PLAN §6.6).
    public func importStandard(of project: WallpaperProject) throws -> ImportStandard {
        guard project.importedFrom != nil else { return .notImported }
        let reader = try HEICReader(url: importedSourceURL(for: project.id))
        guard let metadata = reader.desktopMetadata() else { throw Importer.ImportError.noDynamicMetadata }
        let result = try Importer.phases(for: metadata, imageCount: reader.imageCount)
        return ImportStandard(items: result.items, appearance: result.appearance)
    }

    /// Takes back the changes to one image, or to the whole wallpaper if `entryID` is `nil`
    /// (PLAN §6.6). A single image is refused if its default time is within
    /// ``PhaseRules/minimumSpacing`` of an image that was moved or added; images still at
    /// their own default may be that close, as in the imported file.
    public func resetToStandard(_ entryID: UUID? = nil, in id: UUID, day: SolarDay?) throws -> WallpaperProject {
        let old = try load(id)
        let standard = try importStandard(of: old)
        var project = entryID.map { standard.reset($0, in: old) } ?? standard.reset(old)
        guard project != old else { return old }

        if let entryID, let day, let entry = project.entry(entryID), entry.phase != old.entry(entryID)?.phase,
           let time = day.time(for: entry.phase) {
            for other in project.entries where other.id != entryID && other.phase != standard.item(for: other)?.phase {
                guard let t = day.time(for: other.phase) else { continue }
                if abs(t.timeIntervalSince(time)) < PhaseRules.minimumSpacing { throw PhaseRules.EditError.tooClose(to: other.id) }
            }
        }

        let replaced = old.entries.filter { $0.source != project.entry($0.id)?.source }
        if !replaced.isEmpty { project.masterIsCurrent = false }
        if !project.masterIsCurrent { try useImportedFileAsMaster(&project) }
        project.revision += 1
        try save(project)
        for entry in replaced {
            removeFileIfUnused(entry, in: project, id: id)
            try? FileManager.default.removeItem(at: thumbnailURL(for: entry.id, in: id))
        }
        return project
    }

    /// If only imported images are left, the imported file itself is the master, as right after
    /// the import, and nothing needs to be re-encoded.
    private func useImportedFileAsMaster(_ project: inout WallpaperProject) throws {
        let indices = project.entries.compactMap { entry -> Int? in
            if case .imported(let index) = entry.source { index } else { nil }
        }
        guard !indices.isEmpty, indices.count == project.entries.count else { return }
        let temp = folder(for: project.id).appendingPathComponent("Build/master-\(UUID().uuidString).heic")
        do {
            try Self.cloneWritable(importedSourceURL(for: project.id), to: temp)
            _ = try FileManager.default.replaceItemAt(masterURL(for: project.id), withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        for (i, index) in indices.enumerated() { project.entries[i].masterIndex = index }
        project.masterIsCurrent = true
    }

    private func copyIntoImages(_ url: URL, project id: UUID) throws -> String {
        let ext = url.pathExtension.isEmpty ? "img" : url.pathExtension.lowercased()
        let name = "\(UUID().uuidString).\(ext)"
        try FileManager.default.createDirectory(at: imagesDirectory(for: id), withIntermediateDirectories: true)
        try Self.cloneWritable(url, to: imagesDirectory(for: id).appendingPathComponent(name))
        return name
    }

    /// Clones (APFS) or copies a file and makes the copy writable by the user. Copies keep
    /// the source's permissions, and a read-only source would make the copy unpatchable.
    public static func cloneWritable(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.copyItem(at: source, to: destination)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: destination.path)
    }

    private func removeFileIfUnused(_ entry: ImageEntry, in project: WallpaperProject, id: UUID) {
        guard let name = Self.imagesFileName(of: entry.source),
              !project.entries.contains(where: { $0.id != entry.id && Self.imagesFileName(of: $0.source) == name })
        else { return }
        try? FileManager.default.removeItem(at: imagesDirectory(for: id).appendingPathComponent(name))
    }

    private static func imagesFileName(of source: ImageEntry.Source) -> String? {
        switch source {
        case .imported: nil
        case .file(let name), .fileImage(let name, _): name
        }
    }

    // MARK: - Build

    /// A master encoded by ``encodeMaster(for:progress:)`` that is not in use yet.
    public struct EncodedMaster: Sendable {
        /// A folder of its own: ImageIO leaves a hidden file behind when encoding is aborted.
        var folder: URL
        var url: URL { folder.appendingPathComponent("master.heic") }
        /// The entries in the order of their images in the file.
        var entries: [ImageEntry]
    }

    /// Encodes a new master from all entries of `project` (PLAN §8.1). Takes long, so it runs in
    /// the background while the project may be edited; it changes nothing in the project.
    /// Pass the result to ``finishBuild(of:_:)`` where the project is edited.
    public func encodeMaster(for project: WallpaperProject, progress: (Int, Int) -> Void = { _, _ in }) throws -> EncodedMaster {
        guard let pixelSize = project.pixelSize, !project.entries.isEmpty else { throw StoreError.noImages }
        let entries = project.sortedEntries
        // Placeholder metadata; the daily update writes the real values.
        let placeholder = DesktopMetadata.encodeSolar(
            appearance: Appearance(light: 0, dark: 0),
            points: entries.indices.map { SolarPoint(altitude: 0, azimuth: 0, index: $0) })

        let encoded = EncodedMaster(folder: folder(for: project.id).appendingPathComponent("Build/\(UUID().uuidString)", isDirectory: true),
                                    entries: entries)
        var readers: [URL: HEICReader] = [:]
        do {
            try FileManager.default.createDirectory(at: encoded.folder, withIntermediateDirectories: true)
            try HEICBuilder.build(to: encoded.url, count: entries.count, pixelSize: pixelSize, solarBase64: placeholder, image: { i in
                let (url, index) = sourceURL(of: entries[i], in: project.id)
                if readers[url] == nil { readers[url] = try HEICReader(url: url) }
                return try readers[url]!.image(at: index)
            }, progress: { progress($0, entries.count) })
        } catch {
            try? FileManager.default.removeItem(at: encoded.folder)
            throw error
        }
        return encoded
    }

    /// Ends a build that started from `started`: puts the new master in use and gives every entry
    /// its new `masterIndex`. All edits made since then are kept. If images were added or replaced
    /// meanwhile, the result is discarded and the returned project still has
    /// `masterIsCurrent == false`: build again.
    public func finishBuild(of started: WallpaperProject, _ result: Result<EncodedMaster, Error>) throws -> WallpaperProject {
        defer { if case .success(let master) = result { try? FileManager.default.removeItem(at: master.folder) } }
        var project = try load(started.id)
        // Reset to the imported file meanwhile: that master is the right one.
        if project.masterIsCurrent, !started.masterIsCurrent { return project }

        let encoded: EncodedMaster
        switch result {
        case .success(let master):
            encoded = master
        case .failure(let error):
            // Expected if an image was replaced or deleted before its turn: its file is gone.
            let before = Dictionary(uniqueKeysWithValues: started.entries.map { ($0.id, $0.source) })
            let now = Dictionary(uniqueKeysWithValues: project.entries.map { ($0.id, $0.source) })
            guard before == now else { return project }
            throw error
        }

        let indices = project.entries.compactMap { entry in
            encoded.entries.firstIndex { $0.id == entry.id && $0.source == entry.source }
        }
        guard indices.count == project.entries.count else { return project }
        for (i, index) in indices.enumerated() { project.entries[i].masterIndex = index }
        _ = try FileManager.default.replaceItemAt(masterURL(for: project.id), withItemAt: encoded.url)
        project.masterIsCurrent = true
        project.revision += 1
        try save(project)
        return project
    }

    /// ``encodeMaster(for:progress:)`` and ``finishBuild(of:_:)`` in one step.
    public func rebuildMaster(_ id: UUID, progress: (Int, Int) -> Void = { _, _ in }) throws -> WallpaperProject {
        let project = try load(id)
        return try finishBuild(of: project, Result { try encodeMaster(for: project, progress: progress) })
    }

    // MARK: - Thumbnails

    /// Returns the cached thumbnail, generating it if needed.
    public func thumbnail(for entry: ImageEntry, in projectID: UUID) -> URL? {
        let url = thumbnailURL(for: entry.id, in: projectID)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let (source, index) = sourceURL(of: entry, in: projectID)
        guard let reader = try? HEICReader(url: source), let data = reader.thumbnailJPEG(at: index) else { return nil }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        return url
    }

    /// A large version for the preview (PLAN §12), not cached. Sharp on a 4K screen; larger
    /// originals are scaled down to save memory.
    public func previewImage(for entry: ImageEntry, in projectID: UUID) -> CGImage? {
        let (source, index) = sourceURL(of: entry, in: projectID)
        return (try? HEICReader(url: source))?.image(at: index, maxPixelSize: 3_840)
    }

    // MARK: - Coding

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
