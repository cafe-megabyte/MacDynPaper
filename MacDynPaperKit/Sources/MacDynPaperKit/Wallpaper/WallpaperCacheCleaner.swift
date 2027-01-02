#if os(macOS)
import CryptoKit
import Foundation
import os

/// Deletes the copies macOS keeps of outputs that are no longer the wallpaper (PLAN §19).
///
/// The wallpaper agent stores an uncompressed bitmap of every image it has shown and never deletes
/// it. Its files are named `<SHA-256 of the image file's path>-<width>-<height>-<image index>-<modification
/// date>.bmp`, so the entries of our outputs can be told from those of other wallpapers.
public struct WallpaperCacheCleaner: Sendable {
    public enum CleanError: Error { case accessDenied }

    public struct Result: Sendable {
        /// The outputs that have no entries any more.
        public var cleaned: Set<String> = []
        public var removedFiles = 0
        public var removedBytes = 0
    }

    public static var systemDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches/extension-com.apple.wallpaper.extension.image",
            isDirectory: true)
    }

    private static let log = Logger(subsystem: "de.cafe-megabyte.MacDynPaper", category: "cache")

    public let directory: URL

    public init(directory: URL = WallpaperCacheCleaner.systemDirectory) {
        self.directory = directory
    }

    /// Deletes the entries of the outputs `names` in `outputDirectory`; the files themselves may be gone.
    ///
    /// Only call it once the user has allowed access to the folder in an open panel: macOS 27 doesn't
    /// ask, it refuses and shows "Data Access Blocked" for every attempt.
    public func clean(_ names: [String], in outputDirectory: URL) throws -> Result {
        let fm = FileManager.default
        var result = Result(cleaned: Set(names))
        let files: [URL]
        do {
            files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        } catch CocoaError.fileReadNoSuchFile {
            return result
        } catch CocoaError.fileReadNoPermission {
            Self.log.error("no access to the wallpaper cache")
            throw CleanError.accessDenied
        }

        let owners = Dictionary(names.map { (Self.key(for: outputDirectory.appendingPathComponent($0)), $0) },
                                uniquingKeysWith: { first, _ in first })
        for file in files {
            guard let key = file.lastPathComponent.split(separator: "-").first, let name = owners[String(key)],
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            do {
                try fm.removeItem(at: file)
                result.removedFiles += 1
                result.removedBytes += values.fileSize ?? 0
            } catch {
                Self.log.error("\(file.lastPathComponent, privacy: .public) not deleted: \(error.localizedDescription, privacy: .public)")
                result.cleaned.remove(name)
            }
        }
        if result.removedFiles > 0 {
            Self.log.notice("deleted \(result.removedFiles) cached images, \(result.removedBytes / 1_000_000) MB")
        }
        return result
    }

    /// What the names of an image file's entries start with.
    static func key(for image: URL) -> String {
        SHA256.hash(data: Data(image.path.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
