import Foundation

/// Produces today's output file for a project (PLAN §8.2): clone the master, patch the XMP.
public struct WallpaperUpdater: Sendable {
    public enum UpdateError: Error, CustomStringConvertible {
        case notBuilt
        case tooFewImages
        case unsupportedDay

        public var description: String {
            switch self {
            case .notBuilt: "the wallpaper has not been built yet"
            case .tooFewImages: "the wallpaper needs at least two images"
            case .unsupportedDay: "the sun path at this location is degenerate today"
            }
        }
    }

    public struct Output: Sendable {
        public var url: URL
        public var projection: Projector.Result
        public var strategy: String
    }

    public let store: ProjectStore

    public init(store: ProjectStore) {
        self.store = store
    }

    /// Writes a new output file for `project` on the solar day containing `date`, for macOS' sun
    /// `model`, with the times moved by the weather's `dimming` (PLAN §17). The caller applies it and then calls ``cleanOutputs(keeping:)``.
    public func makeOutput(for project: WallpaperProject, at coordinate: Coordinate, model: MacOSSun.Model,
                           date: Date = Date(), dimming: SkyDimming? = nil) throws -> Output {
        guard project.isActivatable else { throw UpdateError.tooFewImages }
        guard project.masterIsCurrent else { throw UpdateError.notBuilt }
        let day = SolarDay.containing(date, at: coordinate)
        guard let projection = Projector.project(project, on: day, model: model, dimming: dimming), let base64 = projection.solarBase64 else {
            throw day.isSupported ? UpdateError.notBuilt : UpdateError.unsupportedDay
        }

        let fm = FileManager.default
        try fm.createDirectory(at: store.outputDirectory, withIntermediateDirectories: true)
        let output = store.outputDirectory.appendingPathComponent("\(UUID().uuidString).heic")
        // `copyItem` uses clonefile() on APFS and falls back to a regular copy elsewhere.
        try ProjectStore.cloneWritable(store.masterURL(for: project.id), to: output)

        let strategy: String
        do {
            strategy = try HEIFPatcher.replaceSolar(in: output, with: base64).rawValue
        } catch {
            // Fallback: re-encode the master's images with the new metadata (slow).
            try? fm.removeItem(at: output)
            let reader = try HEICReader(url: store.masterURL(for: project.id))
            guard let size = project.pixelSize else { throw UpdateError.notBuilt }
            try HEICBuilder.build(to: output, count: reader.imageCount, pixelSize: size, solarBase64: base64,
                                  image: { try reader.image(at: $0) })
            strategy = "rebuilt (\(error))"
        }
        return Output(url: output, projection: projection, strategy: strategy)
    }

    /// Deletes every file in `Output/` except the given names.
    public func cleanOutputs(keeping names: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: store.outputDirectory, includingPropertiesForKeys: nil) else { return }
        for file in files where !names.contains(file.lastPathComponent) {
            try? fm.removeItem(at: file)
        }
    }
}
