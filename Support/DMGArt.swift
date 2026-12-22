// Generates the art of the disk image: `swift Support/DMGArt.swift`, run in the project folder.
//   Support/DMG/Background.tiff    window background, 1x and 2x
//   Support/DMG/VolumeIcon.icns    icon of the mounted volume: a drive with the app icon
// The positions match Scripts/dmg_layout.swift: icons of 128 pt, centered at (160, 210) and (480, 210).
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

func draw(_ width: Int, _ height: Int, scale: CGFloat, _ body: (CGContext) -> Void) -> NSBitmapImageRep {
    let ctx = CGContext(data: nil, width: Int(CGFloat(width) * scale), height: Int(CGFloat(height) * scale),
                        bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: scale, y: scale)
    ctx.interpolationQuality = .high
    body(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    rep.size = NSSize(width: width, height: height)
    return rep
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

// MARK: - Background (origin at the bottom left; taller than the window, so no edge ever shows)

func background(_ ctx: CGContext) {
    let W: CGFloat = 640, H: CGFloat = 480
    ctx.drawLinearGradient(gradient([c(0.42, 0.64, 0.92), c(0.74, 0.80, 0.95), c(1.0, 0.78, 0.64), c(1.0, 0.86, 0.56)], [0, 0.45, 0.82, 1]),
                           start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 235), options: [.drawsAfterEndLocation])

    // The names of the icons lie on the two front dunes. Black and white text are both readable
    // there, because Finder chooses the text color by the appearance of the Mac.
    func dune(_ base: CGFloat, _ amp: CGFloat, _ phase: CGFloat, _ color: CGColor) {
        let path = CGMutablePath()
        path.move(to: .zero)
        for i in 0 ... 128 {
            let t = CGFloat(i) / 128
            path.addLine(to: CGPoint(x: W * t, y: base + amp * sin(t * .pi * 1.6 + phase)))
        }
        path.addLine(to: CGPoint(x: W, y: 0))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()
    }
    dune(268, 12, 0.6, c(0.96, 0.72, 0.52))
    dune(232, 12, 2.2, c(0.74, 0.43, 0.33))
    dune(120, 14, 4.0, c(0.66, 0.36, 0.29))

    // The sun's path is the arrow from the app to the Applications folder.
    let center = CGPoint(x: 320, y: 322), radius = CGSize(width: 122, height: 92)
    func point(_ degrees: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius.width * cos(degrees * .pi / 180), y: center.y + radius.height * sin(degrees * .pi / 180))
    }
    let arc = CGMutablePath()
    arc.addLines(between: stride(from: CGFloat(158), through: 16, by: -1).map(point))
    ctx.setStrokeColor(c(1, 1, 1, 0.95))
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineDash(phase: 0, lengths: [12, 11])
    ctx.addPath(arc)
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    let tip = point(8), back = point(20)
    let angle = atan2(tip.y - back.y, tip.x - back.x)
    for side in [CGFloat(1), -1] {
        ctx.move(to: tip)
        ctx.addLine(to: CGPoint(x: tip.x - 24 * cos(angle + side * 0.62), y: tip.y - 24 * sin(angle + side * 0.62)))
    }
    ctx.strokePath()

    // The sun, on its way.
    let sun = point(118)
    ctx.drawRadialGradient(gradient([c(1, 0.92, 0.58, 0.95), c(1, 0.80, 0.50, 0)], [0, 1]),
                           startCenter: sun, startRadius: 0, endCenter: sun, endRadius: 58, options: [])
    ctx.setFillColor(c(1, 0.94, 0.64))
    ctx.fillEllipse(in: CGRect(x: sun.x - 19, y: sun.y - 19, width: 38, height: 38))
}

// MARK: - Volume icon (1024 pt)

func volumeIcon(_ ctx: CGContext, appIcon: CGImage) {
    // Drive: the top seen from above, tapering to the back, and the front edge.
    let top = CGMutablePath()
    top.move(to: CGPoint(x: 92, y: 300))
    top.addLine(to: CGPoint(x: 196, y: 820))
    top.addQuadCurve(to: CGPoint(x: 256, y: 868), control: CGPoint(x: 206, y: 868))
    top.addLine(to: CGPoint(x: 768, y: 868))
    top.addQuadCurve(to: CGPoint(x: 828, y: 820), control: CGPoint(x: 818, y: 868))
    top.addLine(to: CGPoint(x: 932, y: 300))
    top.closeSubpath()
    let front = CGPath(roundedRect: CGRect(x: 84, y: 150, width: 856, height: 190), cornerWidth: 52, cornerHeight: 52, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: c(0, 0, 0, 0.38))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(top)
    ctx.addPath(front)
    ctx.setFillColor(c(0.8, 0.81, 0.83))
    ctx.fillPath()
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(top)
    ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.80, 0.82, 0.85), c(0.95, 0.96, 0.97)], [0, 1]),
                           start: CGPoint(x: 0, y: 868), end: CGPoint(x: 0, y: 320), options: [])
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(front)
    ctx.clip()
    ctx.drawLinearGradient(gradient([c(0.90, 0.91, 0.93), c(0.66, 0.68, 0.72)], [0, 1]),
                           start: CGPoint(x: 0, y: 340), end: CGPoint(x: 0, y: 150), options: [])
    ctx.restoreGState()
    ctx.addPath(front)
    ctx.setStrokeColor(c(1, 1, 1, 0.65))
    ctx.setLineWidth(5)
    ctx.strokePath()
    ctx.setFillColor(c(1.0, 0.78, 0.36))
    ctx.fillEllipse(in: CGRect(x: 836, y: 227, width: 36, height: 36))

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: c(0, 0, 0, 0.35))
    ctx.draw(appIcon, in: CGRect(x: 312, y: 400, width: 400, height: 400))
    ctx.restoreGState()
}

// MARK: - Files

func run(_ tool: String, _ arguments: [String]) throws {
    let process = try Process.run(URL(fileURLWithPath: tool), arguments: arguments)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(tool) failed") }
}

let output = URL(fileURLWithPath: "Support/DMG")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let tiff = NSBitmapImageRep.representationOfImageReps(
    in: [draw(640, 480, scale: 1, background), draw(640, 480, scale: 2, background)], using: .tiff,
    properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
try tiff.write(to: output.appendingPathComponent("Background.tiff"))

let appIcon = NSImage(contentsOfFile: "docs/images/icon-light.png")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = work.appendingPathComponent("VolumeIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let rep = draw(1024, 1024, scale: CGFloat(size * scale) / 1024) { volumeIcon($0, appIcon: appIcon) }
        rep.size = NSSize(width: size, height: size)
        try rep.representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
try run("/usr/bin/iconutil", ["-c", "icns", "-o", output.appendingPathComponent("VolumeIcon.icns").path, iconset.path])
try FileManager.default.removeItem(at: work)
