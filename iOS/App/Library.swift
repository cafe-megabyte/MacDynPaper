import CoreGraphics
import Foundation
import MacDynPaperKit

/// Changes the wallpapers, one change after the other, and hands each result to the poster.
/// Everything slow happens here, off the main thread.
actor Library {
    typealias Progress = @Sendable (_ done: Int, _ of: Int) -> Void

    struct Added: Sendable {
        /// The wallpaper to show next.
        var last: UUID?
        /// Files whose times could only be guessed.
        var approximate: [String] = []
        var failures: [String] = []
    }

    enum LibraryError: LocalizedError {
        case noImages, wallpaperInImages

        var errorDescription: String? {
            switch self {
            case .noImages: String(localized: "The files contain no images.")
            case .wallpaperInImages: String(localized: "A .dynpaper file is a wallpaper of its own. Import it from the list of wallpapers.")
            }
        }
    }

    private let projects = ProjectStore()
    private let poster: PosterStore
    /// Of the screen.
    private let size: PixelSize

    init(poster: PosterStore, size: PixelSize) {
        self.poster = poster
        self.size = size
    }

    func list() -> [WallpaperProject] { projects.listProjects() }

    // MARK: - For the poster

    /// Prepares whatever the poster doesn't have yet: a change was interrupted, or the screen has
    /// another size. Also removes what is left of deleted wallpapers.
    func publishOutdated(_ progress: Progress) throws {
        let all = list()
        for project in all {
            let published = try? poster.wallpaper(project.id)
            if published?.project != project || published?.size != size {
                try poster.publish(project, from: projects, size: size, progress: progress)
            }
        }
        for wallpaper in poster.wallpapers() where !all.contains(where: { $0.id == wallpaper.project.id }) {
            try poster.removeWallpaper(wallpaper.project.id)
        }
    }

    // MARK: - Adding

    func addSample(named name: String) throws {
        guard let sample = Bundle.main.url(forResource: "Sample", withExtension: ProjectBundle.fileExtension) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var project = try projects.importBundle(from: sample)
        project.name = name
        try projects.save(project)
    }

    /// Finished wallpapers are imported one by one. Single images make up one new wallpaper.
    func add(_ urls: [URL], day: SolarDay?, _ progress: Progress) throws -> Added {
        try reading(urls) { scan in
            var added = Added(failures: scan.unreadable.map { ErrorText.describe(HEICReader.ReadError.cannotOpen($0)) })
            for url in scan.wallpapers {
                do {
                    var project: WallpaperProject
                    if ProjectBundle.isBundle(url) {
                        project = try projects.importBundle(from: url)
                    } else {
                        let result: Importer.Result
                        (project, result) = try projects.importWallpaper(from: url, name: Importer.name(for: url))
                        if result.usedFallback { added.approximate.append(url.lastPathComponent) }
                    }
                    try publishNew(&project, progress)
                    added.last = project.id
                } catch {
                    added.failures.append("\(url.lastPathComponent): \(ErrorText.describe(error))")
                }
            }
            if !scan.single.isEmpty {
                var project = try projects.createEmpty(name: String(localized: "New Wallpaper"))
                do {
                    project = try projects.addImages(scan.single, to: project.id, day: day)
                } catch {
                    try? projects.delete(project.id)
                    throw error
                }
                try publishNew(&project, progress)
                added.last = project.id
            }
            return added
        }
    }

    /// Wallpapers with the same name could not be told apart in the editor of iOS.
    private func publishNew(_ project: inout WallpaperProject, _ progress: Progress) throws {
        let taken = Set(list().filter { $0.id != project.id }.map { $0.name.lowercased() })
        let name = project.name
        var number = 2
        while taken.contains(project.name.lowercased()) {
            project.name = "\(name) \(number)"
            number += 1
        }
        try projects.save(project)
        try poster.publish(project, from: projects, size: size, progress: progress)
    }

    /// Adds single images, and those of dynamic wallpapers with their times.
    func addImages(_ urls: [URL], to id: UUID, day: SolarDay?, _ progress: Progress) throws {
        try reading(urls) { scan in
            guard scan.bundles.isEmpty else { throw LibraryError.wallpaperInImages }
            if let url = scan.unreadable.first { throw HEICReader.ReadError.cannotOpen(url) }
            for url in scan.dynamic { _ = try projects.extractImages(from: url, into: id, day: day) }
            if !scan.single.isEmpty { _ = try projects.addImages(scan.single, to: id, day: day) }
            try poster.publish(projects.load(id), from: projects, size: size, progress: progress)
        }
    }

    /// Files from other apps may only be read between these calls, and those in iCloud are only
    /// downloaded by a coordinated read.
    private func reading<T>(_ urls: [URL], _ work: (ImageScan) throws -> T) throws -> T {
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
        for url in urls {
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { _ in }
            if let error { throw error }
        }
        let scan = ImageScan.scan(urls)
        guard !scan.isEmpty || !scan.unreadable.isEmpty else { throw LibraryError.noImages }
        return try work(scan)
    }

    // MARK: - Changing

    func update(_ id: UUID, _ progress: Progress, _ change: @Sendable (inout WallpaperProject) -> Void) throws {
        try poster.publish(projects.update(id, change), from: projects, size: size, progress: progress)
    }

    func removeImage(_ entryID: UUID, from id: UUID, _ progress: Progress) throws {
        try poster.publish(projects.removeEntry(entryID, from: id), from: projects, size: size, progress: progress)
    }

    func delete(_ id: UUID) throws {
        try projects.delete(id)
        try poster.removeWallpaper(id)
    }

    // MARK: - Exporting

    /// Into a new folder of its own, so that the file can keep its name.
    func export(_ id: UUID) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try projects.exportBundle(of: id, into: folder)
    }

    // MARK: - Images

    /// The original image, small enough for the screen.
    nonisolated func original(of entry: ImageEntry, in id: UUID) -> CGImage? {
        let (url, index) = ProjectStore().sourceURL(of: entry, in: id)
        return (try? HEICReader(url: url))?.image(at: index, maxPixelSize: 3_000)
    }
}
