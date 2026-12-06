import AppKit
import CoreLocation
import Foundation
import ImageIO
import MacDynPaperKit

/// `mdp diagnose`: reports what macOS has as wallpaper right now and which image it should show,
/// next to what MacDynPaper predicts, so a mismatch can be traced on another Mac.
///
/// With `--ab`, it then sets a re-encoded copy of the current wallpaper (images and metadata
/// written fresh by ImageIO, like the probe wallpaper) and asks whether macOS shows a different image.
@MainActor
enum Diagnose {
    static func run(store: ProjectStore, ab: Bool) throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let now = Date()
        let settings = store.loadSettings()
        let projects = store.listProjects()

        print("===== MacDynPaper diagnose =====")
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("now \(stamp(now)), time zone \(TimeZone.current.identifier), UTC offset \(fmt(Double(TimeZone.current.secondsFromGMT()) / 3600, 1)) h")
        print("appearance: \(NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "dark" : "light")")
        print("Location Services (system-wide): \(CLLocationManager.locationServicesEnabled() ? "on" : "off")")
        print("MacDynPaper running: \(NSRunningApplication.runningApplications(withBundleIdentifier: "de.cafe-megabyte.MacDynPaper").isEmpty ? "no" : "yes")")

        print("\n-- settings")
        let active = projects.first { $0.id == settings.activeProjectID }
        print("active project: \(active.map { "\($0.name) (\($0.entries.count) images)" } ?? "none")" + (settings.isPaused ? ", paused" : ""))
        print("location mode: \(settings.locationMode.rawValue)")
        // Like the app (AppModel.resolvedLocation): manual place, last fix, time zone's reference location.
        let stored = (settings.locationMode == .manual ? settings.manualLocation?.coordinate : nil) ?? settings.lastFix?.coordinate
        let coordinate = stored ?? TimeZoneLocation.coordinate()
        // Rounded on purpose: the report is meant to be pasted somewhere.
        print("location: \(coordinate.map { "\(fmt($0.latitude, 0)), \(fmt($0.longitude, 0)) (rounded)" } ?? "none")" +
              (stored == nil && coordinate != nil ? " (estimated from the time zone)" : "") +
              (settings.lastFix.map { ", last fix \(stamp($0.timestamp))" } ?? ""))
        // The model the app uses; the schedules below follow it.
        let model = coordinate.map {
            settings.macOSSun.model(location: $0, locationServicesEnabled: CLLocationManager.locationServicesEnabled())
        } ?? .timeZoneMeridian
        Self.model = model
        print("macOS sun setting: \(settings.macOSSun.rawValue) → \(modelText(model))")
        for (name, m) in [("with location", coordinate.map { MacOSSun.Model.location($0) }), ("without location", .timeZoneMeridian)] {
            guard let m else { continue }
            let sun = MacOSSun.position(at: now, model: m)
            print("  macOS sun now \(name): altitude \(fmt(sun.altitude, 2))°, azimuth \(fmt(sun.azimuth, 2))°" +
                  " → probe #\(probeNumber(sun))")
        }
        if let last = settings.lastProjection {
            print("last projection: day from \(stamp(last.solarDayStart)), macOS sun at " +
                  (last.macOSSunCoordinate.map { "\(fmt($0.latitude, 0)), \(fmt($0.longitude, 0))" } ?? "unknown"))
        }
        let output = settings.currentOutputFile.map { store.outputDirectory.appendingPathComponent($0) }
        for (label, name) in [("current output", settings.currentOutputFile), ("previous output", settings.previousOutputFile)] {
            guard let name else { print("\(label): none"); continue }
            let url = store.outputDirectory.appendingPathComponent(name)
            print("\(label): \(name)" + (FileManager.default.fileExists(atPath: url.path) ? "" : "  (MISSING)"))
        }

        print("\n-- wallpaper per screen (current Space)")
        var seen: Set<URL> = []
        for (screen, url) in zip(NSScreen.screens, WallpaperApplier.currentURLs()) {
            let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
            print("\(screen.localizedName): \(url?.path ?? "none")")
            if let url {
                print("  exists: \(FileManager.default.fileExists(atPath: url.path) ? "yes" : "NO")" +
                      ", is current output: \(url.standardizedFileURL == output?.standardizedFileURL ? "yes" : "no")" +
                      ", options: \(options.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: " "))")
            }
            if let url, seen.insert(url).inserted { describe(url, at: now) }
        }

        if let active, let coordinate {
            print("\n-- MacDynPaper prediction for \(active.name)")
            let day = SolarDay.containing(now, at: coordinate)
            if let result = Projector.project(active, on: day, model: model) {
                let current = result.currentEntryID(at: now)
                for (row, entry) in active.sortedEntries.enumerated() {
                    let time = result.item(for: entry.id).map { clock($0.time) } ?? "  —  "
                    print("  row \(String(format: "%2d", row + 1))  i=\(entry.masterIndex.map(String.init) ?? "-")  \(time)" +
                          (entry.id == current ? "   ← now" : ""))
                }
                print("  \(result.points.count) stored positions; the output should hold the same:")
                printSchedule(result.points, around: now)
            } else {
                print("  unsupported day")
            }
            let source = store.importedSourceURL(for: active.id)
            if FileManager.default.fileExists(atPath: source.path) {
                print("\n-- imported original of \(active.name)")
                describe(source, at: now)
            }
        }
        print("================================")

        if ab, let url = WallpaperApplier.currentURLs().compactMap({ $0 }).first {
            try abTest(url)
        }
        print("Please copy everything from \"MacDynPaper diagnose\" up to here.")
    }

    /// File facts, the metadata as our parser and as ImageIO see it, and macOS's schedule for today.
    static func describe(_ url: URL, at now: Date) {
        guard let reader = try? HEICReader(url: url) else { print("  not readable as HEIC"); return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        print("  file: \(size / 1_000_000) MB, \(reader.imageCount) images, \(reader.pixelSize(at: 0)?.description ?? "?")")
        if let layout = try? HEIFLayout(url: url) {
            print("  XMP item \(layout.xmp.itemID) at \(layout.xmp.fileOffset), \(layout.xmp.length) bytes, file \(layout.fileSize) bytes" +
                  (layout.xmp.fileOffset + layout.xmp.length >= layout.fileSize ? " (appended at the end)" : ""))
        } else {
            print("  HEIF layout: not parsed")
        }
        let ours = reader.xmpPacket()
        let imageIO = imageIOPackets(url)
        print("  XMP packets via ImageIO: \(imageIO.count)" + imageIO.map { "  [image \($0.index): \(attributes($0.text).joined(separator: ", "))]" }.joined())
        print("  apple_desktop attributes (our parser): \(ours.map { attributes($0).joined(separator: ", ") } ?? "none")")
        if let first = imageIO.first?.text, let ours,
           DesktopMetadata.parse(xmp: first) != DesktopMetadata.parse(xmp: ours) {
            print("  !! ImageIO's metadata differs from what our parser reads")
        }
        guard let metadata = reader.desktopMetadata() else { print("  no dynamic metadata"); return }
        switch metadata {
        case let .solar(ap, points):
            print("  solar: \(points.count) positions, appearance \(ap.map { "l=\($0.light) d=\($0.dark)" } ?? "none")")
            printSchedule(points, around: now)
        case let .h24(ap, points):
            print("  h24: \(points.count) times, appearance \(ap.map { "l=\($0.light) d=\($0.dark)" } ?? "none")")
        case let .apr(ap):
            print("  apr: l=\(ap.light) d=\(ap.dark)")
        }
    }

    /// The model the schedules use (set by `run`).
    static var model: MacOSSun.Model = .timeZoneMeridian

    /// The probe wallpaper's number for a sun position (`mdp probe-file`).
    static func probeNumber(_ sun: SunPosition) -> Int {
        let k = Int(((min(max(sun.altitude, -90), 90) + 90) / Probe.step).rounded())
        return (MacOSSun.isAfternoon(sun) ? Probe.altitudes.count : 0) + k
    }

    /// The image macOS should show for each minute of today (MacOSSun), as runs.
    static func printSchedule(_ points: [SolarPoint], around now: Date) {
        let positions = points.map(\.position)
        let pickNow = MacOSSun.select(positions, sun: MacOSSun.position(at: now, model: model)).map { points[$0] }
        if let p = pickNow {
            print("  macOS should show now: i=\(p.index) (stored a=\(fmt(p.position.altitude, 2)) z=\(fmt(p.position.azimuth, 2)))")
        }
        let start = Calendar.current.startOfDay(for: now)
        var runs: [(from: Date, index: Int)] = []
        for minute in 0 ..< 24 * 60 {
            let t = start.addingTimeInterval(Double(minute) * 60)
            guard let k = MacOSSun.select(positions, sun: MacOSSun.position(at: t, model: model)) else { continue }
            if runs.last?.index != points[k].index { runs.append((t, points[k].index)) }
        }
        print("  macOS schedule today: " + runs.map { "\(clock($0.from)) i=\($0.index)" }.joined(separator: ", "))
    }

    static func imageIOPackets(_ url: URL) -> [(index: Int, text: String)] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        return (0 ..< CGImageSourceGetCount(source)).compactMap { i in
            guard let metadata = CGImageSourceCopyMetadataAtIndex(source, i, nil),
                  let data = CGImageMetadataCreateXMPData(metadata, nil) as Data?,
                  let text = String(data: data, encoding: .utf8),
                  text.contains("\(DesktopMetadata.prefix):") else { return nil }
            return (i, text)
        }
    }

    static func attributes(_ xmp: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "\(DesktopMetadata.prefix):([A-Za-z0-9]+)")
        let names = pattern.matches(in: xmp, range: NSRange(xmp.startIndex..., in: xmp)).compactMap {
            Range($0.range(at: 1), in: xmp).map { String(xmp[$0]) }
        }
        var unique: [String] = []
        for n in names where !unique.contains(n) { unique.append(n) }
        return unique
    }

    // MARK: A/B test

    /// Sets an ImageIO re-encoded copy of `url` and asks what macOS shows, then restores.
    static func abTest(_ url: URL) throws {
        guard let reader = try? HEICReader(url: url), case let .solar(ap, points)? = reader.desktopMetadata(),
              let size = reader.pixelSize(at: 0) else {
            print("\nA/B test: the current wallpaper is not a solar wallpaper, skipped.")
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mdp-ab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Probe.workDirectory = dir
        let copy = dir.appendingPathComponent("reencoded.heic")
        print("\nA/B test: re-encoding \(reader.imageCount) images (this can take a minute)…")
        try HEICBuilder.build(to: copy, count: reader.imageCount, pixelSize: size,
                              solarBase64: DesktopMetadata.encodeSolar(appearance: ap, points: points),
                              image: { try reader.image(at: $0) })
        Probe.originals = NSScreen.screens.compactMap { screen in
            NSWorkspace.shared.desktopImageURL(for: screen).map {
                (screen, $0, NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
            }
        }
        Probe.installSignalHandler()
        WallpaperApplier.apply(copy)
        Probe.wait(3)
        print("The re-encoded copy is set now. Does the desktop show a different image than before? Describe it, then Return: ",
              terminator: "")
        fflush(stdout)
        let answer = Probe.readLineKeepingMainFree() ?? ""
        Probe.restore()
        Probe.wait(3) // macOS switches asynchronously; keep the copy until it has.
        try? FileManager.default.removeItem(at: dir)
        print("A/B answer: \(answer)")
    }

    // MARK: Formatting

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }
}
