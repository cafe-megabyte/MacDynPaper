import Foundation
import UniformTypeIdentifiers

/// Sorts dropped files and folders into dynamic wallpapers and single images (PLAN §12).
/// Folders are searched recursively; hidden files, packages and non-images are skipped.
public struct ImageScan: Sendable {
    /// Files with `solar`, `h24` or `apr` metadata.
    public var dynamic: [URL] = []
    /// Images without dynamic metadata.
    public var single: [URL] = []
    /// Image-typed files ImageIO cannot read.
    public var unreadable: [URL] = []
    /// At least one dropped item was a folder.
    public var containsFolder = false

    public var isEmpty: Bool { dynamic.isEmpty && single.isEmpty }

    public static func scan(_ urls: [URL]) -> ImageScan {
        var scan = ImageScan()
        var files: [URL] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentTypeKey]
        for url in urls where url.isFileURL {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true, values?.isPackage != true {
                scan.containsFolder = true
                let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let child = enumerator?.nextObject() as? URL {
                    let v = try? child.resourceValues(forKeys: Set(keys))
                    if v?.isDirectory != true { files.append(child) }
                }
            } else {
                files.append(url)
            }
        }
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        for file in files {
            guard let type = (try? file.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
                  type.conforms(to: .image) else { continue }
            guard let reader = try? HEICReader(url: file), reader.imageCount > 0 else {
                scan.unreadable.append(file)
                continue
            }
            if reader.desktopMetadata() != nil { scan.dynamic.append(file) } else { scan.single.append(file) }
        }
        return scan
    }
}
