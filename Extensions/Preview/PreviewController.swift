import AppKit
import MacDynPaperKit
import QuickLookUI
import SwiftUI

/// Quick Look preview of `.dynpaper` files (PLAN §16).
final class PreviewController: NSViewController, QLPreviewingController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 560))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let content = try await Task.detached(priority: .userInitiated) { try PreviewContent(url: url) }.value
        preferredContentSize = NSSize(width: 800, height: 800 / content.aspect + 110)
        let hosting = NSHostingView(rootView: PreviewView(content: content))
        hosting.sizingOptions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
    }
}

/// Everything the preview shows, read at once: Quick Look asks not to hold files open.
struct PreviewContent: Sendable {
    /// More would be too small to recognize.
    static let maximumThumbnails = 16

    var name: String
    var imageCount: Int
    var pixelSize: PixelSize?
    var light: CGImage?
    var dark: CGImage?
    /// In the order of the day.
    var thumbnails: [CGImage]

    var aspect: CGFloat {
        guard let pixelSize else { return 16 / 9 }
        return min(max(CGFloat(pixelSize.width) / CGFloat(pixelSize.height), 0.75), 3)
    }

    init(url: URL) throws {
        let bundle = try ProjectBundle(url: url)
        let project = bundle.project
        name = bundle.importName
        imageCount = project.entries.count
        pixelSize = project.pixelSize
        light = project.effectiveLightEntry.flatMap { bundle.image(for: $0, maxPixelSize: 1_920) }
        dark = project.effectiveDarkEntry.flatMap { bundle.image(for: $0, maxPixelSize: 1_920) }
        let entries = project.sortedEntries
        let shown = min(entries.count, Self.maximumThumbnails)
        thumbnails = (0 ..< shown).compactMap { bundle.thumbnail(for: entries[$0 * entries.count / shown]) }
    }
}

/// The image for the current appearance, and below it all images through the day.
private struct PreviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: PreviewContent

    var body: some View {
        VStack(spacing: 12) {
            picture(colorScheme == .dark ? content.dark : content.light, aspect: content.aspect, cornerRadius: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 4) {
                ForEach(content.thumbnails.indices, id: \.self) { i in
                    picture(content.thumbnails[i], aspect: content.aspect, cornerRadius: 3)
                }
            }
            .frame(maxHeight: 44)
            HStack(spacing: 6) {
                Text(verbatim: content.name).fontWeight(.semibold)
                Text("\(content.imageCount) images").foregroundStyle(.secondary)
                if let size = content.pixelSize {
                    Text(verbatim: "· \(size.description)").foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
        .padding(16)
    }

    private func picture(_ image: CGImage?, aspect: CGFloat, cornerRadius: CGFloat) -> some View {
        Color.secondary.opacity(0.2)
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}
