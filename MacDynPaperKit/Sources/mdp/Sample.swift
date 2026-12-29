import CoreGraphics
import Foundation
import MacDynPaperKit

/// The wallpaper that comes with the iOS app (iOS/App/Sample.dynpaper): 16 desert scenes with the
/// sun positions of the test fixture. The pictures are square and everything of interest is in the
/// middle, so they work cropped to a phone as well as to a Mac screen.
enum Sample {
    static let side = 2_868

    static func write(to url: URL) throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("mdp-sample-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }

        let heic = temp.appendingPathComponent("Desert.heic")
        let points = Fixture.points
        try HEICBuilder.build(to: heic, count: points.count, pixelSize: PixelSize(width: side, height: side),
                              solarBase64: DesktopMetadata.encodeSolar(appearance: Appearance(light: 0, dark: 15), points: points)) { i in
            scene(points.first { $0.index == i }!.position)
        }
        let store = ProjectStore(root: temp)
        let (project, _) = try store.importWallpaper(from: heic, name: "Desert")
        let bundle = try store.exportBundle(of: project.id, into: temp)
        // Code signing refuses the resource fork of the Finder icon.
        try? fm.removeItem(at: bundle.appendingPathComponent("Icon\r"))
        try? fm.removeItem(at: url)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: bundle.path) {
            try fm.moveItem(at: bundle.appendingPathComponent(name), to: url.appendingPathComponent(name))
        }
        print("wrote \(url.path)")
    }

    private static func scene(_ sun: SunPosition) -> CGImage {
        let s = CGFloat(side), horizon = s * 0.30, a = sun.altitude
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func color(_ c: [CGFloat], _ alpha: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: c + [alpha])! }
        /// Colors by the sun's altitude; the evening is redder than the morning.
        func mix(_ stops: [(Double, [CGFloat])]) -> [CGFloat] {
            let upper = stops.firstIndex { $0.0 >= a } ?? stops.count - 1, lower = max(upper - 1, 0)
            let span = stops[upper].0 - stops[lower].0
            let t = span > 0 ? CGFloat(min(max((a - stops[lower].0) / span, 0), 1)) : 1
            return zip(stops[lower].1, stops[upper].1).map { $0 + ($1 - $0) * t }
        }
        let evening = sun.azimuth > 180
        let top = mix([(-40, [0.01, 0.02, 0.07]), (-12, [0.04, 0.05, 0.18]), (-4, [0.14, 0.14, 0.38]), (2, [0.30, 0.38, 0.68]), (15, [0.22, 0.48, 0.86]), (50, [0.14, 0.42, 0.88])])
        let low = mix([(-40, [0.05, 0.08, 0.20]), (-12, evening ? [0.38, 0.18, 0.34] : [0.22, 0.22, 0.44]),
                       (-4, evening ? [0.86, 0.38, 0.30] : [0.80, 0.52, 0.56]), (2, evening ? [1.0, 0.58, 0.26] : [1.0, 0.76, 0.54]),
                       (15, [0.82, 0.90, 0.98]), (50, [0.72, 0.87, 1.0])])
        let sky = CGGradient(colorsSpace: space, colors: [color(low), color(top)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: s * 0.95),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        if a < -8 {
            var seed: UInt64 = 7
            func random() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            let alpha = CGFloat(min(1, (-a - 8) / 12))
            for _ in 0 ..< 420 {
                let x = random() * s, y = horizon + random() * (s - horizon), r = 1.5 + 3 * random()
                ctx.setFillColor(CGColor(gray: 1, alpha: alpha * (0.3 + 0.7 * random())))
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
        }

        // The sun, and the moon opposite to it, cross the middle 40 % of the picture.
        func disc(azimuth: Double, altitude: Double, radius: CGFloat, core: [CGFloat], glow: [CGFloat], reach: CGFloat) {
            let x = s * (0.30 + 0.40 * CGFloat(min(max((azimuth - 80) / 200, 0), 1)))
            let center = CGPoint(x: x, y: horizon + CGFloat(altitude / 60) * s * 0.38)
            let gradient = CGGradient(colorsSpace: space, colors: [color(glow, 0.75), color(glow, 0)] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius * reach, options: [])
            ctx.setFillColor(color(core))
            ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
        if a > -8 {
            disc(azimuth: sun.azimuth, altitude: a, radius: s * 0.030, core: [1, 0.95, 0.78], glow: a < 8 ? [1, 0.62, 0.32] : [1, 0.94, 0.72], reach: 7)
        } else {
            disc(azimuth: (sun.azimuth + 180).truncatingRemainder(dividingBy: 360), altitude: -a, radius: s * 0.022,
                 core: [0.95, 0.95, 0.90], glow: [0.55, 0.62, 0.85], reach: 5)
        }

        let light = CGFloat(min(max((a + 14) / 30, 0.10), 1))
        for (k, (base, height, phase, shade)) in [(0.33, 0.035, 0.4, [0.74, 0.50, 0.36]), (0.25, 0.045, 2.6, [0.82, 0.54, 0.32]),
                                                   (0.15, 0.050, 4.4, [0.70, 0.42, 0.24])].enumerated() as EnumeratedSequence<[(CGFloat, CGFloat, CGFloat, [CGFloat])]> {
            let path = CGMutablePath()
            path.move(to: .zero)
            for i in 0 ... 200 {
                let x = CGFloat(i) / 200
                path.addLine(to: CGPoint(x: x * s, y: s * (base + height * sin(x * .pi * (3 + CGFloat(k)) + phase))))
            }
            path.addLine(to: CGPoint(x: s, y: 0))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(color(shade.enumerated().map { $1 * light + ($0 == 2 ? 0.06 * (1 - light) : 0) }))
            ctx.fillPath()
        }
        return ctx.makeImage()!
    }
}
