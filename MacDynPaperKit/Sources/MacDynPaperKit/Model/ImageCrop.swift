import CoreGraphics

/// The part of the images that an iPhone shows. One for the whole wallpaper, so that
/// nothing jumps when the image changes.
///
/// Relative to the image, so it fits every screen and images of any size. The Mac app only keeps it.
public struct ImageCrop: Codable, Hashable, Sendable {
    /// The center, from the left and from the top edge, 0 … 1.
    public var x: Double
    public var y: Double
    /// 1 shows as much of the image as fills the screen, 2 half of its width and height.
    public var zoom: Double

    public static let centered = ImageCrop(x: 0.5, y: 0.5, zoom: 1)
    public static let maximumZoom = 5.0

    public init(x: Double, y: Double, zoom: Double) {
        self.x = x
        self.y = y
        self.zoom = zoom
    }

    /// The visible part in pixels, origin at the top left. Always has the shape of `screen` and lies
    /// within the image, whatever the values are: they may come from someone else's file.
    public func rect(in image: CGSize, for screen: CGSize) -> CGRect {
        let zoom = Self.clamp(zoom, 1, Self.maximumZoom, default: 1)
        let scale = max(screen.width / image.width, screen.height / image.height) * zoom
        let width = min(image.width, screen.width / scale), height = min(image.height, screen.height / scale)
        return CGRect(x: Self.clamp(x * image.width - width / 2, 0, image.width - width, default: (image.width - width) / 2),
                      y: Self.clamp(y * image.height - height / 2, 0, image.height - height, default: (image.height - height) / 2),
                      width: width, height: height)
    }

    /// The same part with the center where it really is, so that dragging has no dead travel.
    public func normalized(in image: CGSize, for screen: CGSize) -> ImageCrop {
        let rect = rect(in: image, for: screen)
        return ImageCrop(x: rect.midX / image.width, y: rect.midY / image.height,
                         zoom: Self.clamp(zoom, 1, Self.maximumZoom, default: 1))
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double, default fallback: Double) -> Double {
        value.isFinite ? min(max(value, lower), upper) : fallback
    }
}
