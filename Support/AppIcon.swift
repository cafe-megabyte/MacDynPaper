// Generates the app icon art: `swift Support/AppIcon.swift <light|dark> <out.png>`.
// Full-bleed 1024 px; macOS masks it to the app-icon shape.
// Light: sunrise, sun low in the east (left). Dark: dusk, sun high in the west (right).
// Output goes to MacDynPaper/Resources/AppIcon.icon/Assets/{Sunrise,Dusk}.png (PLAN §14).
import AppKit
import CoreGraphics

let style = CommandLine.arguments[1]
let isDark = style == "dark"
let size = 1024
let space = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}
let S = CGFloat(size)
let horizon = S * 0.38

// Sky.
let skyColors = isDark
    ? [c(0.07, 0.10, 0.28), c(0.33, 0.22, 0.52), c(0.96, 0.55, 0.36), c(1.0, 0.80, 0.50)]
    : [c(0.42, 0.64, 0.92), c(0.74, 0.80, 0.95), c(1.0, 0.76, 0.62), c(1.0, 0.86, 0.52)]
let sky = CGGradient(colorsSpace: space, colors: skyColors as CFArray, locations: [0, 0.45, 0.80, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: horizon), options: [.drawsAfterEndLocation])

// Sun path arc (dashed).
ctx.setStrokeColor(c(1, 1, 1, isDark ? 0.35 : 0.55))
ctx.setLineWidth(10)
ctx.setLineDash(phase: 0, lengths: [28, 22])
ctx.addArc(center: CGPoint(x: S / 2, y: horizon), radius: S * 0.36, startAngle: 0, endAngle: .pi, clockwise: false)
ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])

// Sun on the arc, glow first.
let angle = isDark ? CGFloat.pi * 0.30 : CGFloat.pi * 0.80
let sunCenter = CGPoint(x: S / 2 + S * 0.36 * cos(angle), y: horizon + S * 0.36 * sin(angle))
let glowColors = isDark
    ? [c(1, 0.92, 0.6, 0.85), c(1, 0.8, 0.4, 0)]
    : [c(1, 0.90, 0.55, 0.95), c(1, 0.70, 0.40, 0)]
let glow = CGGradient(colorsSpace: space, colors: glowColors as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: sunCenter, startRadius: 0, endCenter: sunCenter,
                       endRadius: S * (isDark ? 0.20 : 0.26), options: [])
ctx.setFillColor(isDark ? c(1, 0.95, 0.72) : c(1, 0.93, 0.62))
ctx.fillEllipse(in: CGRect(x: sunCenter.x - S * 0.075, y: sunCenter.y - S * 0.075, width: S * 0.15, height: S * 0.15))

// Dunes in front (three layers).
func dune(_ base: CGFloat, _ amp: CGFloat, _ phase: CGFloat, _ color: CGColor) {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 0, y: 0))
    p.addLine(to: CGPoint(x: 0, y: base))
    for i in 0 ... 64 {
        let x = S * CGFloat(i) / 64
        p.addLine(to: CGPoint(x: x, y: base + amp * sin(CGFloat(i) / 64 * .pi * 1.6 + phase)))
    }
    p.addLine(to: CGPoint(x: S, y: 0))
    p.closeSubpath()
    ctx.addPath(p)
    ctx.setFillColor(color)
    ctx.fillPath()
}
let duneColors = isDark
    ? [c(0.55, 0.30, 0.38), c(0.30, 0.16, 0.30), c(0.15, 0.08, 0.20)]
    : [c(0.96, 0.72, 0.52), c(0.88, 0.56, 0.40), c(0.72, 0.40, 0.32)]
dune(S * 0.40, S * 0.035, 0.6, duneColors[0])
dune(S * 0.27, S * 0.05, 2.2, duneColors[1])
dune(S * 0.13, S * 0.04, 4.0, duneColors[2])

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
