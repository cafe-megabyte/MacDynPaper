import Foundation

/// A project's state right after its import, for "Reset to Default" (PLAN §6.6). Derived from
/// `Source/imported.heic`, which never changes.
///
/// Only images that came with the import have a default. Deleted images don't come back, and
/// images added later stay as they are.
public struct ImportStandard: Sendable {
    var items: [Importer.Phased] = []
    var appearance: Appearance?

    /// Projects that were not imported: no image has a default, light and dark are automatic.
    static let notImported = ImportStandard()

    /// The imported image `entry` started as; `nil` for images added later.
    func item(for entry: ImageEntry) -> Importer.Phased? {
        let index: Int
        if case .imported(let i) = entry.source {
            index = i
        } else if let i = entry.importedIndex {
            index = i
        } else if let original = entry.original {
            // Replaced before `importedIndex` was recorded: the stored timing identifies it.
            return items.first { $0.original == original }
        } else {
            return nil
        }
        // The metadata may use an image more than once, at different times.
        return items.first { $0.index == index && $0.original == entry.original }
            ?? items.first { $0.index == index }
    }

    /// `project` with every imported image, and light and dark mode, back at their defaults.
    public func reset(_ project: WallpaperProject) -> WallpaperProject {
        var result = project
        for i in result.entries.indices { reset(&result.entries[i]) }
        result.lightEntryID = entryID(forIndex: appearance?.light, in: project)
        result.darkEntryID = entryID(forIndex: appearance?.dark, in: project)
        return result
    }

    /// `project` with only this image back at its default: time, picture, and whether it is the
    /// light or dark image. Unchanged if the image has no default.
    public func reset(_ entryID: UUID, in project: WallpaperProject) -> WallpaperProject {
        guard let i = project.entries.firstIndex(where: { $0.id == entryID }),
              item(for: project.entries[i]) != nil else { return project }
        var result = project
        reset(&result.entries[i])
        let light = self.entryID(forIndex: appearance?.light, in: project)
        if (light == entryID) != (project.lightEntryID == entryID) { result.lightEntryID = light }
        let dark = self.entryID(forIndex: appearance?.dark, in: project)
        if (dark == entryID) != (project.darkEntryID == entryID) { result.darkEntryID = dark }
        return result
    }

    private func reset(_ entry: inout ImageEntry) {
        guard let item = item(for: entry) else { return }
        entry.phase = item.phase
        if entry.source != .imported(index: item.index) {
            entry.source = .imported(index: item.index)
            entry.masterIndex = nil
        }
        entry.importedIndex = nil
    }

    private func entryID(forIndex index: Int?, in project: WallpaperProject) -> UUID? {
        guard let index else { return nil }
        return project.entries.first { item(for: $0)?.index == index }?.id
    }
}
