import Foundation
import UniformTypeIdentifiers

/// Sorts dropped files and folders into finished wallpapers and single images (PLAN §12).
/// Folders are searched recursively; hidden files, other packages and non-images are skipped.
public struct ImageScan: Sendable {
    /// Files with `solar`, `h24` or `apr` metadata.
    public var dynamic: [URL] = []
    /// Exported wallpapers (``ProjectBundle``).
    public var bundles: [URL] = []
    /// Images without dynamic metadata.
    public var single: [URL] = []
    /// Image-typed files ImageIO cannot read.
    public var unreadable: [URL] = []
    /// At least one dropped item was a folder.
    public var containsFolder = false

    public var isEmpty: Bool { dynamic.isEmpty && bundles.isEmpty && single.isEmpty }

    /// Everything that becomes a wallpaper of its own, in the order of the files.
    public var wallpapers: [URL] { Self.sorted(dynamic + bundles) }

    public static func scan(_ urls: [URL]) -> ImageScan {
        var scan = ImageScan()
        var files: [URL] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentTypeKey]
        for url in urls where url.isFileURL {
            // By extension, so that it also works where the package type isn't registered.
            if ProjectBundle.isBundle(url) {
                scan.bundles.append(url)
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true, values?.isPackage != true {
                scan.containsFolder = true
                let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let child = enumerator?.nextObject() as? URL {
                    if ProjectBundle.isBundle(child) {
                        scan.bundles.append(child)
                        enumerator?.skipDescendants()
                        continue
                    }
                    let v = try? child.resourceValues(forKeys: Set(keys))
                    if v?.isDirectory != true { files.append(child) }
                }
            } else {
                files.append(url)
            }
        }
        scan.bundles = sorted(scan.bundles)
        for file in sorted(files) {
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

    private static func sorted(_ files: [URL]) -> [URL] {
        files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
