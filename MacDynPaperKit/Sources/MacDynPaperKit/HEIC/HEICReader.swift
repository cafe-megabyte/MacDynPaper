import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Read-only access to an image file: image count, pixel sizes, images and desktop metadata.
public struct HEICReader {
    public enum ReadError: Error, CustomStringConvertible {
        case cannotOpen(URL)
        case noImage(Int)

        public var description: String {
            switch self {
            case .cannotOpen(let url): "cannot read image file \(url.lastPathComponent)"
            case .noImage(let i): "image \(i) cannot be decoded"
            }
        }
    }

    public let url: URL
    private let source: CGImageSource

    public init(url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw ReadError.cannotOpen(url) }
        self.url = url
        self.source = source
    }

    public var imageCount: Int { CGImageSourceGetCount(source) }

    public func pixelSize(at index: Int) -> PixelSize? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        // Respect EXIF orientation 5–8 (rotated by 90°).
        if let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, (5 ... 8).contains(o) {
            return PixelSize(width: h, height: w)
        }
        return PixelSize(width: w, height: h)
    }

    /// Decodes an image, applying its EXIF orientation.
    public func image(at index: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixelSize(at: index)?.width ?? 0, pixelSize(at: index)?.height ?? 0),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
           let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, o != 1,
           let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
            return image
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            throw ReadError.noImage(index)
        }
        return image
    }

    /// The raw XMP packet: from the HEIF item if possible, else re-serialized by ImageIO.
    public func xmpPacket() -> String? {
        if let layout = try? HEIFLayout(url: url),
           let data = try? layout.readXMP(from: url),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        for index in 0 ..< imageCount {
            if let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil),
               let data = CGImageMetadataCreateXMPData(metadata, nil) as Data?,
               let text = String(data: data, encoding: .utf8),
               text.contains("\(DesktopMetadata.prefix):") {
                return text
            }
        }
        return nil
    }

    public func desktopMetadata() -> DesktopMetadata? {
        xmpPacket().flatMap(DesktopMetadata.parse(xmp:))
    }

    /// A decoded image of at most `maxPixelSize` on its longer side, upright.
    public func image(at index: Int, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// A small JPEG thumbnail.
    public func thumbnailJPEG(at index: Int, maxPixelSize: Int = 320) -> Data? {
        guard let thumb = image(at: index, maxPixelSize: maxPixelSize) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
