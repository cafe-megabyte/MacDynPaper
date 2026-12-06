import MacDynPaperKit
import SwiftUI

/// Small sun-position glyph (PLAN §12): x = time of the solar day (midnight → noon → midnight),
/// y = altitude, with a horizon line, today's altitude curve and a dot for this image.
struct SunGlyph: View {
    let day: SolarDay
    let time: Date
    let altitude: Double
    let band: SolarPhase.Band

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let maxAlt = max(abs(day.noonAltitude), abs(day.startAltitude), abs(day.endAltitude), 1)
            func y(_ alt: Double) -> CGFloat { h / 2 - CGFloat(alt / maxAlt) * (h / 2 - 2) }

            var horizon = Path()
            horizon.move(to: CGPoint(x: 0, y: h / 2))
            horizon.addLine(to: CGPoint(x: w, y: h / 2))
            context.stroke(horizon, with: .color(.secondary.opacity(0.6)), lineWidth: 0.75)

            var curve = Path()
            let length = day.end.timeIntervalSince(day.start)
            for i in 0 ... 48 {
                let t = day.start.addingTimeInterval(length * Double(i) / 48)
                let a = SolarCalculator.position(at: t, coordinate: day.coordinate).altitude
                let p = CGPoint(x: w * day.fraction(of: t), y: y(a))
                if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
            }
            context.stroke(curve, with: .color(.secondary), lineWidth: 1)

            let dot = CGPoint(x: w * day.fraction(of: time), y: y(altitude))
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 3, y: dot.y - 3, width: 6, height: 6)), with: .color(color))
        }
        .frame(width: 36, height: 20)
        .accessibilityHidden(true)
    }

    private var color: Color {
        switch band {
        case .day: .orange
        case .twilight: .purple
        case .night: .blue
        }
    }
}
