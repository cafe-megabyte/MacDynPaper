import MacDynPaperKit
import SwiftUI

/// Content of the floating preview: the selected image as the wallpaper shows it, i.e. cropped
/// to the wallpaper's format, with its time and phase (PLAN §12).
struct PreviewView: View {
    static let captionHeight: CGFloat = 34

    @Environment(AppModel.self) private var model
    @State private var loader = PreviewLoader()

    private struct Request: Hashable {
        var projectID: UUID
        var entry: UUID
        var source: ImageEntry.Source
        /// The view stays alive in the closed panel: load nothing then, and load on reopening.
        var isOpen: Bool
    }

    var body: some View {
        let project = model.selectedProjectID.flatMap(model.project)
        let entry = model.selectedImageID.flatMap { project?.entry($0) }
        Group {
            if let project, let entry {
                // Until the next image is decoded, the last one stays, together with its caption.
                content(project, shown: loader.shownID.flatMap(project.entry) ?? entry)
                    .task(id: Request(projectID: project.id, entry: entry.id, source: entry.source,
                                      isOpen: model.isPreviewOpen)) {
                        guard model.isPreviewOpen else { return loader.clear() }
                        await loader.show(entry, of: project, store: model.store)
                    }
            } else {
                ContentUnavailableView("No Image Selected", systemImage: "photo",
                                       description: Text("Click an image in the list."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Also without a selected image.
        .onChange(of: model.isPreviewOpen) { if !model.isPreviewOpen { loader.clear() } }
        .onChange(of: model.selectedProjectID) { loader.clear() }
    }

    private func content(_ project: WallpaperProject, shown: ImageEntry) -> some View {
        VStack(spacing: 0) {
            // The same area for every image of a wallpaper, whatever its own format.
            Color.clear
                .aspectRatio(aspect(project), contentMode: .fit)
                .overlay {
                    if let image = loader.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else if loader.failed {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            caption(shown)
                .frame(height: Self.captionHeight)
        }
    }

    private func aspect(_ project: WallpaperProject) -> CGFloat {
        guard let size = project.pixelSize, size.height > 0 else { return 16 / 9 }
        return CGFloat(size.width) / CGFloat(size.height)
    }

    private func caption(_ entry: ImageEntry) -> some View {
        HStack(spacing: 6) {
            if let time = model.shownDay?.time(for: entry.phase) {
                Text(time.roundedToMinute.formatted(date: .omitted, time: .shortened))
                    .monospacedDigit().fontWeight(.semibold)
            }
            if let day = model.previewDay {
                Text(model.date(ofDay: day), format: .dateTime.day().month(.abbreviated))
            }
            Text(verbatim: "\(entry.phase.bandText) · \(entry.phase.halfText)")
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
    }
}

/// Decodes images for the preview off the main thread and keeps the last few, plus the
/// neighbors of the current one, so that switching back and forth is immediate.
@MainActor
@Observable
private final class PreviewLoader {
    private(set) var image: CGImage?
    private(set) var shownID: UUID?
    private(set) var failed = false

    private struct Key: Hashable {
        var projectID: UUID
        var source: ImageEntry.Source
    }

    /// Most recently used last.
    @ObservationIgnored private var cache: [(key: Key, image: CGImage)] = []
    private static let cacheLimit = 6

    func show(_ entry: ImageEntry, of project: WallpaperProject, store: ProjectStore) async {
        let image = await load(entry, of: project, store: store)
        guard !Task.isCancelled else { return }
        self.image = image
        shownID = entry.id
        failed = image == nil

        let entries = project.sortedEntries
        guard let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        for j in [i + 1, i - 1] where entries.indices.contains(j) {
            guard !Task.isCancelled else { return }
            _ = await load(entries[j], of: project, store: store)
        }
    }

    func clear() {
        image = nil
        shownID = nil
        failed = false
        cache = []
    }

    private func load(_ entry: ImageEntry, of project: WallpaperProject, store: ProjectStore) async -> CGImage? {
        let key = Key(projectID: project.id, source: entry.source)
        if let i = cache.firstIndex(where: { $0.key == key }) {
            let hit = cache.remove(at: i)
            cache.append(hit)
            return hit.image
        }
        let image = await Task.detached(priority: .userInitiated) {
            store.previewImage(for: entry, in: project.id)
        }.value
        if let image, !Task.isCancelled {
            cache.append((key, image))
            if cache.count > Self.cacheLimit { cache.removeFirst() }
        }
        return image
    }
}
