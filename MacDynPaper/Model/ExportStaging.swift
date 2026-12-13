import Foundation
import MacDynPaperKit
import UniformTypeIdentifiers

extension UTType {
    /// An exported wallpaper (PLAN §16), declared in the app's Info.plist.
    static let dynpaper = UTType(exportedAs: ProjectBundle.typeIdentifier, conformingTo: .package)
}

/// Temporary place for bundles on their way out of the app. Exporting there first is quick, because
/// the images are cloned; only then they are copied to another, maybe slow volume.
enum ExportStaging {
    private static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("MacDynPaper-Export", isDirectory: true)
    }

    /// Whether a file is one of ours, dragged from the sidebar back into the window.
    static func contains(_ url: URL) -> Bool {
        url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    /// A new, empty folder. Old ones are deleted, but not at once: the app a bundle was dropped on
    /// may still be reading it.
    static func makeFolder() throws -> URL {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.creationDateKey]
        for old in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? [] {
            let created = try? old.resourceValues(forKeys: Set(keys)).creationDate
            if (created ?? .distantPast).timeIntervalSinceNow < -24 * 3_600 { try? fm.removeItem(at: old) }
        }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
