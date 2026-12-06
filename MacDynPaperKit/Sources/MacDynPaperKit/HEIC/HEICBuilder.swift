import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Encodes a multi-image HEIC with `apple_desktop:solar` metadata (PLAN §8.1).
public enum HEICBuilder {
    public enum BuildError: Error, CustomStringConvertible {
        case cannotCreateDestination
        case cannotRender(Int)
        case finalizeFailed

        public var description: String {
            switch self {
            case .cannotCreateDestination: "cannot create HEIC destination"
            case .cannotRender(let i): "cannot render image \(i)"
            case .finalizeFailed: "HEIC encoding failed"
            }
        }
    }

    public static let quality = 0.9

    /// Writes `count` images to `url`. `image(i)` supplies image `i`; images that don't match
    /// `pixelSize` are scaled to fill and center-cropped. The metadata goes on image 0.
    /// `progress` is called after each image with the number of images done.
    public static func build(
        to url: URL,
        count: Int,
        pixelSize: PixelSize,
        solarBase64: String,
        image: (Int) throws -> CGImage,
        progress: (Int) -> Void = { _ in }
    ) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, count, nil) else {
            throw BuildError.cannotCreateDestination
        }
        let metadata = CGImageMetadataCreateMutable()
        CGImageMetadataRegisterNamespaceForPrefix(metadata, DesktopMetadata.namespace as CFString,
                                                  DesktopMetadata.prefix as CFString, nil)
        CGImageMetadataSetValueWithPath(metadata, nil, "\(DesktopMetadata.prefix):solar" as CFString, solarBase64 as CFString)

        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        for i in 0 ..< count {
            try autoreleasepool {
                let source = try image(i)
                guard let fitted = fill(source, to: pixelSize) else { throw BuildError.cannotRender(i) }
                if i == 0 {
                    CGImageDestinationAddImageAndMetadata(dest, fitted, metadata, options)
                } else {
                    CGImageDestinationAddImage(dest, fitted, options)
                }
            }
            progress(i + 1)
        }
        guard CGImageDestinationFinalize(dest) else { throw BuildError.finalizeFailed }
    }

    /// Scale to fill and center-crop. Returns the image unchanged if it already has the size.
    public static func fill(_ image: CGImage, to size: PixelSize) -> CGImage? {
        if image.width == size.width, image.height == size.height { return image }
        let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.displayP3)!
        guard let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        let scale = max(Double(size.width) / Double(image.width), Double(size.height) / Double(image.height))
        let w = Double(image.width) * scale, h = Double(image.height) * scale
        context.draw(image, in: CGRect(x: (Double(size.width) - w) / 2, y: (Double(size.height) - h) / 2, width: w, height: h))
        return context.makeImage()
    }
}
