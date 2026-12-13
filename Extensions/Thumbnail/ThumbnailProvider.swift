import MacDynPaperKit
import QuickLookThumbnailing

/// Draws the Finder icon of `.dynpaper` files that lost their own icon on the way, e.g. in a zip
/// archive (PLAN §16).
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let bundle = try ProjectBundle(url: request.fileURL)
            // There is no appearance to ask for in an extension without windows.
            let isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            guard let entry = isDark ? bundle.project.effectiveDarkEntry : bundle.project.effectiveLightEntry,
                  let image = bundle.image(for: entry, maxPixelSize: Int(max(request.maximumSize.width, request.maximumSize.height) * request.scale))
            else { throw CocoaError(.fileReadCorruptFile) }
            // In the format of the wallpaper; macOS adds the frame.
            let format = bundle.project.pixelSize ?? PixelSize(width: image.width, height: image.height)
            let scale = min(request.maximumSize.width / CGFloat(format.width), request.maximumSize.height / CGFloat(format.height))
            let size = CGSize(width: max(CGFloat(format.width) * scale, request.minimumSize.width),
                              height: max(CGFloat(format.height) * scale, request.minimumSize.height))
            handler(QLThumbnailReply(contextSize: size) { context in
                // The context is measured in pixels, not in points.
                BundleIcon.fill(context.boundingBoxOfClipPath, with: image, in: context)
                return true
            }, nil)
        } catch {
            handler(nil, error)
        }
    }
}
