import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The Finder icon of an exported wallpaper (PLAN §16): its light image, and in dark mode its
/// dark image.
///
/// It is a custom icon like the one pasted into the Finder's Info window, except that the `icns`
/// data also has a dark variant, as in macOS' own folder icons. macOS switches between the two,
/// also on Macs without MacDynPaper.
public enum BundleIcon {
    /// Large enough for every icon size in the Finder, small enough to be drawn when a drag starts.
    static let largestPixelSize = 512

    /// Draws an image as a rounded picture in the middle of a square icon. `size` is the format of
    /// the wallpaper; the image is cropped to it.
    static func draw(_ image: CGImage, format: PixelSize?, in context: CGContext, side: CGFloat) {
        let format = format ?? PixelSize(width: image.width, height: image.height)
        // Very wide or tall wallpapers would leave little to see.
        let aspect = min(max(CGFloat(format.width) / CGFloat(max(format.height, 1)), 2 / 3), 16 / 9)
        let room = side * 0.92
        let size = aspect >= 1 ? CGSize(width: room, height: room / aspect) : CGSize(width: room * aspect, height: room)
        let frame = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        let outline = CGPath(roundedRect: frame, cornerWidth: side * 0.06, cornerHeight: side * 0.06, transform: nil)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -side * 0.01), blur: side * 0.03,
                          color: CGColor(gray: 0, alpha: 0.4))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.addPath(outline)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(outline)
        context.clip()
        fill(frame, with: image, in: context)
        context.restoreGState()

        // A fine edge, so that dark images stand out from a dark window.
        context.addPath(outline)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        context.setLineWidth(max(side / 256, 0.5))
        context.strokePath()
    }

    /// Draws an image so that it fills `frame`, cropped in the middle like a wallpaper.
    public static func fill(_ frame: CGRect, with image: CGImage, in context: CGContext) {
        context.interpolationQuality = .high
        let scale = max(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
        let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2,
                                       width: drawn.width, height: drawn.height))
    }

    /// Gives the folder `bundle` its icon.
    static func set(light: CGImage, dark: CGImage, size: PixelSize?, on bundle: URL) throws {
        let icns = try icns(light: light, dark: dark, format: size)
        let file = bundle.appendingPathComponent("Icon\r")
        try Data().write(to: file)
        try setAttribute("com.apple.ResourceFork", resourceFork(icns: icns), on: file)
        // Finder flags at byte 8: the file is invisible, the folder has a custom icon.
        try setAttribute("com.apple.FinderInfo", finderInfo(flags: 0x4000), on: file)
        try setAttribute("com.apple.FinderInfo", finderInfo(flags: 0x0400), on: bundle)
    }

    // MARK: - icns

    /// Type codes with their pixel sizes; 2x versions share the size of the next larger one.
    private static let images: [(types: [String], pixels: Int)] = [
        (["ic11"], 32), (["ic12"], 64), (["ic07"], 128), (["ic13", "ic08"], 256), (["ic14", "ic09"], largestPixelSize),
    ]

    static func icns(light: CGImage, dark: CGImage, format: PixelSize?) throws -> Data {
        // The dark variant is a nested file without its header.
        let body = try elements(light, format: format) + element(Data([0xFD, 0xD9, 0x2F, 0xA8]), elements(dark, format: format))
        return element(Data("icns".utf8), body)
    }

    private static func elements(_ image: CGImage, format: PixelSize?) throws -> Data {
        var result = Data()
        for (types, pixels) in images {
            let png = try png(image, format: format, pixels: pixels)
            for type in types { result += element(Data(type.utf8), png) }
        }
        return result
    }

    private static func element(_ type: Data, _ content: Data) -> Data {
        type + bigEndian(UInt32(content.count + 8)) + content
    }

    private static func png(_ image: CGImage, format: PixelSize?, pixels: Int) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        draw(image, format: format, in: context, side: CGFloat(pixels))
        let data = NSMutableData()
        guard let result = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    // MARK: - Resource fork and Finder info

    /// A resource fork with one resource: `icns` with the ID of custom icons.
    static func resourceFork(icns: Data) -> Data {
        let customIcon = UInt16(bitPattern: -16_455)
        let data = bigEndian(UInt32(icns.count)) + icns

        // One type with one resource, whose data starts at 0 and which has no name.
        let types = bigEndian(UInt16(0)) + Data("icns".utf8) + bigEndian(UInt16(0)) + bigEndian(UInt16(10))
        let reference = bigEndian(customIcon) + bigEndian(UInt16.max) + bigEndian(UInt32(0)) + bigEndian(UInt32(0))
        let headerSize = 28
        let map = Data(count: headerSize - 4) + bigEndian(UInt16(headerSize))
            + bigEndian(UInt16(headerSize + types.count + reference.count)) + types + reference

        let start = 256
        let header = bigEndian(UInt32(start)) + bigEndian(UInt32(start + data.count))
            + bigEndian(UInt32(data.count)) + bigEndian(UInt32(map.count))
        return header + Data(count: start - header.count) + data + map
    }

    private static func finderInfo(flags: UInt16) -> Data {
        Data(count: 8) + bigEndian(flags) + Data(count: 22)
    }

    private static func bigEndian(_ value: some FixedWidthInteger) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func setAttribute(_ name: String, _ data: Data, on url: URL) throws {
        let result = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, $0.count, 0, 0) }
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
