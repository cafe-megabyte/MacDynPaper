import AppKit
import CoreLocation
import Foundation
import MacDynPaperKit

/// `mdp probe`: measures where macOS itself places the sun when it picks a `solar` image.
///
/// The probe wallpaper holds one numbered image per sun altitude, in 0.5° steps from −90° to
/// +90°, once in the morning half (azimuth 90°) and once in the afternoon half (azimuth 270°).
/// The user reads the number macOS shows, a few times a few minutes apart. The tool compares
/// those altitudes with the real sun at several candidate locations and fits the location
/// that explains them (assuming macOS picks the image of nearest altitude in the current half).
@MainActor
enum Probe {
    nonisolated static let step = 0.5
    nonisolated static let altitudes: [Double] = stride(from: -90.0, through: 90.0, by: step).map { $0 }
    nonisolated static let size = PixelSize(width: 640, height: 360)

    struct Sample {
        var date: Date
        var number: Int
        var altitude: Double { altitudes[number % altitudes.count] }
        var afternoon: Bool { number >= altitudes.count }
    }

    /// Original wallpaper per screen, restored at the end, on "q" and on Ctrl-C.
    nonisolated(unsafe) static var originals: [(NSScreen, URL, [NSWorkspace.DesktopImageOptionKey: Any])] = []
    nonisolated(unsafe) static var signalSource: DispatchSourceSignal?
    nonisolated(unsafe) static var workDirectory: URL?

    static func run(samples: Int, intervalMinutes: Double, appLocation: Coordinate?) throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        printEnvironment(appLocation)
        if NSRunningApplication.runningApplications(withBundleIdentifier: "de.cafe-megabyte.MacDynPaper").isEmpty == false {
            print("\nMacDynPaper is running and may replace the probe. Quit it first (⌘Q), then run again.")
            exit(1)
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mdp-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        workDirectory = dir
        let master = dir.appendingPathComponent("probe.heic")
        print("\nBuilding the probe wallpaper (\(altitudes.count * 2) images)…")
        try write(to: master)

        originals = NSScreen.screens.compactMap { screen in
            NSWorkspace.shared.desktopImageURL(for: screen).map {
                (screen, $0, NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
            }
        }
        installSignalHandler()

        print("""

        The probe is now set as wallpaper, several times in a row. Each time, look at the
        desktop (move windows aside, or press ⌘F3 / swipe for "Show Desktop") and type the
        number you see, then Return. Type q to stop early.
        """)
        var results: [Sample] = []
        for k in 1 ... samples {
            if k > 1 {
                print("\nWaiting \(fmt(intervalMinutes, 0)) minutes for the next sample…")
                wait(intervalMinutes * 60)
            }
            // A new file name each time: macOS caches wallpapers by path.
            let copy = dir.appendingPathComponent("probe-\(k).heic")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: master, to: copy)
            let setAt = Date()
            WallpaperApplier.apply(copy)
            wait(3)
            print("Sample \(k)/\(samples) (\(timeFormatter.string(from: setAt))) – number on the desktop: ", terminator: "")
            fflush(stdout)
            guard let line = readLineKeepingMainFree()?.trimmingCharacters(in: .whitespaces), line.lowercased() != "q" else { break }
            guard let n = Int(line.trimmingCharacters(in: CharacterSet(charactersIn: "#"))), n >= 0, n < altitudes.count * 2 else {
                print("  not a probe number, sample skipped")
                continue
            }
            results.append(Sample(date: setAt, number: n))
        }
        restore()
        try? FileManager.default.removeItem(at: dir)
        report(results, appLocation: appLocation)
    }

    /// Waits while the main queue keeps running, so Ctrl-C can restore the wallpaper there.
    static func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Reads one line on a background thread; the main queue keeps running meanwhile.
    static func readLineKeepingMainFree() -> String? {
        final class Box: @unchecked Sendable { var done = false; var line: String? }
        let box = Box()
        Thread.detachNewThread {
            let line = readLine()
            DispatchQueue.main.async { box.line = line; box.done = true }
        }
        while !box.done { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        return box.line
    }

    // MARK: Probe file

    static func write(to url: URL) throws {
        var points: [SolarPoint] = []
        for (half, azimuth) in [(0, 90.0), (1, 270.0)] {
            for (k, a) in altitudes.enumerated() {
                points.append(SolarPoint(altitude: a, azimuth: azimuth, index: half * altitudes.count + k))
            }
        }
        let base64 = DesktopMetadata.encodeSolar(appearance: Appearance(light: 0, dark: 0), points: points)
        try HEICBuilder.build(to: url, count: points.count, pixelSize: size, solarBase64: base64) { label($0) }
    }

    /// Dark image with the number 20 times, so some copies stay visible beside open windows.
    static func label(_ number: Int) -> CGImage {
        let w = CGFloat(size.width), h = CGFloat(size.height)
        let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.12, green: 0.14, blue: 0.20, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let text = NSAttributedString(string: "\(number)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 36, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let s = text.size()
        for fx in [0.14, 0.32, 0.5, 0.68, 0.86] {
            for fy in [0.15, 0.38, 0.62, 0.85] {
                text.draw(at: NSPoint(x: w * fx - s.width / 2, y: h * fy - s.height / 2))
            }
        }
        NSGraphicsContext.current = nil
        return ctx.makeImage()!
    }

    // MARK: Restore

    nonisolated static func restore() {
        for (screen, url, options) in originals {
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
        }
        if !originals.isEmpty { print("\nOriginal wallpaper restored.") }
        originals = []
    }

    static func installSignalHandler() {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler {
            Probe.restore()
            if let dir = workDirectory { try? FileManager.default.removeItem(at: dir) }
            exit(130)
        }
        source.resume()
        signalSource = source
    }

    // MARK: Report

    static func printEnvironment(_ appLocation: Coordinate?) {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let tz = TimeZone.current
        print("macOS \(os)")
        print("time zone \(tz.identifier), UTC\(tz.secondsFromGMT() >= 0 ? "+" : "")\(fmt(Double(tz.secondsFromGMT()) / 3600, 1)) h")
        print("Location Services (system-wide): \(CLLocationManager.locationServicesEnabled() ? "on" : "off")")
        if let c = appLocation {
            print("MacDynPaper location: \(fmt(c.latitude, 3)), \(fmt(c.longitude, 3))")
        } else {
            print("MacDynPaper location: none stored")
        }
    }

    static func candidates(_ appLocation: Coordinate?) -> [(String, Coordinate)] {
        var list: [(String, Coordinate)] = []
        if let appLocation { list.append(("MacDynPaper location", appLocation)) }
        if let tz = TimeZoneLocation.coordinate() { list.append(("time-zone city", tz)) }
        let meridian = Double(TimeZone.current.secondsFromGMT()) / 3600 * 15
        list.append(("equator, time-zone meridian", Coordinate(latitude: 0, longitude: meridian)))
        return list
    }

    /// The image macOS would show for a sun position, assuming "nearest altitude in the same half".
    static func expectedAltitude(_ sun: SunPosition) -> (altitude: Double, afternoon: Bool) {
        let clamped = min(max(sun.altitude, altitudes.first!), altitudes.last!)
        return ((clamped / step).rounded() * step, sun.azimuth > 180)
    }

    static func report(_ samples: [Sample], appLocation: Coordinate?) {
        print("\n===== MacDynPaper probe report =====")
        printEnvironment(appLocation)
        guard !samples.isEmpty else { print("no samples"); return }
        print("\nsamples (what macOS used):")
        for s in samples {
            print("  \(timeFormatter.string(from: s.date))  #\(s.number)  altitude \(fmt(s.altitude, 1))°  \(s.afternoon ? "afternoon" : "morning")")
        }
        print("\nreal sun at candidate locations (altitude, half):")
        for (name, c) in candidates(appLocation) {
            var line = "  \(name) (\(fmt(c.latitude, 1)), \(fmt(c.longitude, 1))):"
            var hits = 0
            for s in samples {
                let sun = SolarCalculator.position(at: s.date, coordinate: c)
                let e = expectedAltitude(sun)
                if abs(e.altitude - s.altitude) <= step, e.afternoon == s.afternoon { hits += 1 }
                line += "  \(fmt(sun.altitude, 1))° \(sun.azimuth > 180 ? "pm" : "am")"
            }
            print(line + "  → matches \(hits)/\(samples.count)")
        }

        // Fit: every location whose sun explains all samples within the probe resolution.
        var fits: [(error: Double, c: Coordinate)] = []
        for lat in stride(from: -80.0, through: 80.0, by: 1) {
            for lon in stride(from: -180.0, to: 180.0, by: 1) {
                let c = Coordinate(latitude: lat, longitude: lon)
                var error = 0.0
                for s in samples {
                    let sun = SolarCalculator.position(at: s.date, coordinate: c)
                    if (sun.azimuth > 180) != s.afternoon { error = .infinity; break }
                    error += pow(sun.altitude - s.altitude, 2)
                }
                if error.isFinite { fits.append((error, c)) }
            }
        }
        fits.sort { $0.error < $1.error }
        print("\nbest-fitting locations (rms error):")
        for f in fits.prefix(8) {
            print("  \(fmt(f.c.latitude, 0)), \(fmt(f.c.longitude, 0))  rms \(fmt((f.error / Double(samples.count)).squareRoot(), 2))°")
        }
        print("====================================")
        print("Please copy everything from \"MacDynPaper probe report\" up to here.")
    }
}
