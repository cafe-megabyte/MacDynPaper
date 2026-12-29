import AppKit
import CoreLocation
import CoreText
import Foundation
import MacDynPaperKit
import UniformTypeIdentifiers

// mdp — MacDynPaper debug command (PLAN §14).

let usage = """
usage: mdp <command> [options]

  info <file>                       show metadata, sun-path fit and imported phases
  import <file> [--name N]          import a dynamic wallpaper as a new project
  list                              list projects
  project <id|name> [--lat L --lon L] [--date ISO8601]
                                    show today's projected times and sun positions
  apply <id|name> [--lat L --lon L] build today's output and set it as wallpaper
  current                           print the wallpaper URL of every screen
  set <file>                        set any file as wallpaper on every screen
  fixture <out.heic>                write the small dynamic wallpaper used by the tests
  sample <out.dynpaper>             write the wallpaper that comes with the iOS app
  probe [--samples N] [--interval MIN]
                                    measure where macOS places the sun (interactive)
  probe-file <out.heic>             write the probe wallpaper (722 numbered images) to test by hand
  weather [--source brightsky|openmeteo|met] [--model M] [--station DWD-ID] [--stations] [--lat L --lon L]
                                    fetch the weather and show how it moves sunrise and sunset
  diagnose [--ab]                   report the wallpaper macOS has and the image it should show;
                                    --ab also sets a re-encoded copy for comparison (interactive)

Common options: --root <dir> (store root, default: ~/Library/Application Support/MacDynPaper)
                --macos location|tz (macOS' sun: at the location, or without one on the
                time-zone meridian; default: the app's setting)
Without --lat/--lon the time zone's reference location is used.
"""

var args = Array(CommandLine.arguments.dropFirst())

@MainActor func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i ... i + 1)
    return value
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("mdp: \(message)\n".utf8))
    exit(1)
}

let root = option("--root").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
let store = ProjectStore(root: root ?? ProjectStore.defaultRoot)
let lat = option("--lat").flatMap(Double.init)
let lon = option("--lon").flatMap(Double.init)
let date = option("--date").flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
let name = option("--name")
let macOSOption = option("--macos")

/// macOS' sun model for project and apply: `--macos`, else the app's setting.
@MainActor func sunModel(_ c: Coordinate) -> MacOSSun.Model {
    switch macOSOption {
    case "location": return .location(c)
    case "tz": return .timeZoneMeridian
    case nil:
        return store.loadSettings().macOSSun.model(location: c, locationServicesEnabled: CLLocationManager.locationServicesEnabled())
    case let other?: fail("--macos must be location or tz, not \(other)")
    }
}

func modelText(_ model: MacOSSun.Model) -> String {
    switch model {
    case .location: "at the location"
    case .timeZoneMeridian: "without location (equator, time-zone meridian)"
    }
}

@MainActor func coordinate() -> Coordinate {
    if let lat, let lon { return Coordinate(latitude: lat, longitude: lon) }
    guard let c = TimeZoneLocation.coordinate() else { fail("no --lat/--lon and no time-zone location") }
    print("location: time zone \(TimeZone.current.identifier) → \(fmt(c.latitude, 3)), \(fmt(c.longitude, 3))")
    return c
}

func fmt(_ v: Double, _ digits: Int = 1) -> String { String(format: "%.\(digits)f", v) }

let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
}()

@MainActor func findProject(_ key: String) -> WallpaperProject {
    let projects = store.listProjects()
    if let id = UUID(uuidString: key), let p = projects.first(where: { $0.id == id }) { return p }
    if let p = projects.first(where: { $0.name == key }) { return p }
    fail("no project '\(key)'")
}

@MainActor func printProjection(_ project: WallpaperProject, _ c: Coordinate) {
    let day = SolarDay.containing(date, at: c)
    print("solar day \(day.start) – \(day.end), noon \(timeFormatter.string(from: day.noon)), " +
          "noon alt \(fmt(day.noonAltitude)), midnight alt \(fmt(day.startAltitude))/\(fmt(day.endAltitude))")
    let model = sunModel(c)
    print("macOS sun: \(modelText(model))")
    guard let result = Projector.project(project, on: day, model: model) else { print("unsupported day"); return }
    for entry in project.sortedEntries {
        guard let item = result.item(for: entry.id) else { continue }
        let offset = day.dayOffset(of: item.time)
        let marker = offset == 0 ? "  " : (offset > 0 ? "+1" : "−1")
        print("  \(timeFormatter.string(from: item.time)) \(marker)  i=\(entry.masterIndex.map(String.init) ?? "-")" +
              "  a=\(fmt(item.position.altitude, 2))  z=\(fmt(item.position.azimuth, 2))" +
              "  \(entry.phase.half.rawValue) \(fmt(entry.phase.level, 2)) (\(entry.phase.band.rawValue))")
    }
    if let id = result.currentEntryID(at: date), let entry = project.entries.first(where: { $0.id == id }) {
        print("now (\(timeFormatter.string(from: date))): i=\(entry.masterIndex.map(String.init) ?? "-"), \(result.points.count) stored positions")
    }
}

guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()

switch command {
case "info":
    guard let path = args.first else { fail("info needs a file") }
    let reader = try HEICReader(url: URL(fileURLWithPath: path))
    print("images: \(reader.imageCount), size: \(reader.pixelSize(at: 0)?.description ?? "?")")
    guard let metadata = reader.desktopMetadata() else { print("no dynamic metadata"); exit(0) }
    print("kind: \(metadata.kind.rawValue)")
    switch metadata {
    case let .solar(ap, points):
        print("appearance: \(ap.map { "l=\($0.light) d=\($0.dark)" } ?? "none")")
        for p in points.sorted(by: { $0.index < $1.index }) {
            print("  i=\(p.index)  a=\(fmt(p.position.altitude, 3))  z=\(fmt(p.position.azimuth, 3))")
        }
    case let .h24(ap, points):
        print("appearance: \(ap.map { "l=\($0.light) d=\($0.dark)" } ?? "none")")
        for p in points { print("  i=\(p.index)  t=\(fmt(p.time, 4))") }
    case let .apr(ap):
        print("appearance: l=\(ap.light) d=\(ap.dark)")
    }
    let result = try Importer.phases(for: metadata, imageCount: reader.imageCount)
    if let fit = result.fit {
        print("fit: latitude \(fmt(fit.latitude, 2)), declination \(fmt(fit.declination, 2)), rms \(fmt(fit.rms, 3))" +
              (result.usedFallback ? " → fallback" : ""))
    }
    print("phases (day order):")
    for item in result.items.sorted(by: { $0.phase < $1.phase }) {
        print("  i=\(item.index)  \(item.phase.half.rawValue)  \(fmt(item.phase.level, 2))")
    }

case "import":
    guard let path = args.first else { fail("import needs a file") }
    let url = URL(fileURLWithPath: path)
    let (project, result) = try store.importWallpaper(from: url, name: name ?? url.deletingPathExtension().lastPathComponent)
    print("imported \(project.entries.count) images as \(project.id) (\(result.kind.rawValue)\(result.usedFallback ? ", fallback" : ""))")

case "list":
    let settings = store.loadSettings()
    for p in store.listProjects() {
        print("\(p.id)  \(p.name)  \(p.entries.count) images\(p.id == settings.activeProjectID ? "  [active]" : "")")
    }

case "project":
    guard let key = args.first else { fail("project needs an id or name") }
    printProjection(findProject(key), coordinate())

case "apply":
    guard let key = args.first else { fail("apply needs an id or name") }
    let project = findProject(key)
    let c = coordinate()
    let updater = WallpaperUpdater(store: store)
    let output = try updater.makeOutput(for: project, at: c, model: sunModel(c), date: date)
    print("output \(output.url.lastPathComponent) (\(output.strategy))")
    printProjection(project, c)
    let failures = MainActor.assumeIsolated { WallpaperApplier.apply(output.url) }
    for f in failures { print("failed on \(f.screenName): \(f.message)") }
    var settings = store.loadSettings()
    settings.previousOutputFile = settings.currentOutputFile
    settings.currentOutputFile = output.url.lastPathComponent
    settings.activeProjectID = project.id
    try store.saveSettings(settings)
    updater.cleanOutputs(keeping: Set([settings.currentOutputFile, settings.previousOutputFile].compactMap { $0 }))

case "current":
    MainActor.assumeIsolated {
        for (screen, url) in zip(NSScreen.screens, WallpaperApplier.currentURLs()) {
            print("\(screen.localizedName): \(url?.path ?? "none")")
        }
    }

case "set":
    guard let path = args.first else { fail("set needs a file") }
    let failures = MainActor.assumeIsolated { WallpaperApplier.apply(URL(fileURLWithPath: path)) }
    for f in failures { print("failed on \(f.screenName): \(f.message)") }

case "probe":
    let samples = option("--samples").flatMap(Int.init) ?? 3
    let interval = option("--interval").flatMap(Double.init) ?? 4
    let settings = store.loadSettings()
    let appLocation = settings.locationMode == .manual ? settings.manualLocation?.coordinate : settings.lastFix?.coordinate
    try MainActor.assumeIsolated { try Probe.run(samples: samples, intervalMinutes: interval, appLocation: appLocation) }

case "probe-file":
    guard let path = args.first else { fail("probe-file needs an output file") }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    try MainActor.assumeIsolated { try Probe.write(to: url) }
    print("wrote \(url.path)")
    print("number n: altitude \(fmt(Probe.altitudes[0], 1))° + (n mod \(Probe.altitudes.count)) × \(fmt(Probe.step, 1))°, " +
          "0…\(Probe.altitudes.count - 1) morning, \(Probe.altitudes.count)…\(2 * Probe.altitudes.count - 1) afternoon")

case "diagnose":
    let ab = args.contains("--ab")
    try MainActor.assumeIsolated { try Diagnose.run(store: store, ab: ab) }

case "weather":
    let sourceName = option("--source") ?? "openmeteo"
    let source: WeatherSource = switch sourceName {
    case "brightsky": .brightSky
    case "openmeteo": .openMeteo
    case "met": .metNorway
    default: fail("--source must be brightsky, openmeteo or met")
    }
    var weather = WeatherSettings()
    if let model = option("--model") {
        guard let m = OpenMeteoModel(rawValue: model) else { fail("unknown Open-Meteo model \(model)") }
        weather.openMeteoModel = m
    }
    if let id = option("--station") {
        weather.station = WeatherStation(dwdID: id, wmoID: nil, name: id, coordinate: coordinate(), height: 0)
    }
    let place = coordinate(), listStations = args.contains("--stations"), when = date, settings = weather
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await WeatherCommand.run(source: source, settings: settings, coordinate: place, date: when, listStations: listStations)
        done.signal()
    }
    done.wait()

case "fixture":
    guard let path = args.first else { fail("fixture needs an output file") }
    try Fixture.write(to: URL(fileURLWithPath: path))

case "sample":
    guard let path = args.first else { fail("sample needs an output file") }
    try Sample.write(to: URL(fileURLWithPath: path))

default:
    print(usage)
    exit(1)
}

/// The test fixture (Tests/Fixtures/SolarSample.heic): 16 small desert scenes whose `solar`
/// metadata carries the sun positions of Apple's Mojave wallpaper (light 0, dark 15), so the
/// tests exercise a real-world sun path without shipping a 130 MB sample.
enum Fixture {
    static let size = PixelSize(width: 160, height: 90)

    static let points: [SolarPoint] = [
        (0, -0.343, 270.933), (1, -10.240, 81.776), (2, -4.248, 86.335), (3, 1.389, 90.813),
        (4, 7.167, 95.307), (5, 13.086, 99.921), (6, 40.416, 129.187), (7, 53.433, 182.233),
        (8, 38.793, 233.552), (9, 11.089, 261.872), (10, 5.185, 266.443), (11, -6.248, 275.442),
        (12, -12.208, 280.070), (13, -39.489, 309.419), (14, -52.753, 2.175), (15, -38.047, 53.509),
    ].map { SolarPoint(altitude: $0.1, azimuth: $0.2, index: $0.0) }

    static func write(to url: URL) throws {
        let base64 = DesktopMetadata.encodeSolar(appearance: Appearance(light: 0, dark: 15), points: points)
        try? FileManager.default.removeItem(at: url)
        try HEICBuilder.build(to: url, count: points.count, pixelSize: size, solarBase64: base64) { i in
            scene(points.first { $0.index == i }!.position)
        }
        print("wrote \(url.path)")
    }

    /// Sky colored by the sun's altitude, the sun at its azimuth, and dunes in front.
    static func scene(_ sun: SunPosition) -> CGImage {
        let w = CGFloat(size.width), h = CGFloat(size.height), horizon = h * 0.38
        let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let a = sun.altitude
        // (altitude, zenith color, horizon color)
        let stops: [(Double, [CGFloat], [CGFloat])] = [
            (-18, [0.02, 0.03, 0.10], [0.06, 0.08, 0.18]),
            (-6, [0.10, 0.10, 0.30], [0.45, 0.25, 0.45]),
            (2, [0.30, 0.35, 0.65], [1.00, 0.60, 0.30]),
            (15, [0.25, 0.50, 0.90], [0.75, 0.87, 1.00]),
        ]
        func mix(_ pick: ((Double, [CGFloat], [CGFloat])) -> [CGFloat]) -> CGColor {
            let upper = stops.firstIndex { $0.0 >= a } ?? stops.count - 1
            let lower = max(upper - 1, 0)
            let span = stops[upper].0 - stops[lower].0
            let t = span > 0 ? CGFloat(min(max((a - stops[lower].0) / span, 0), 1)) : 1
            let c0 = pick(stops[lower]), c1 = pick(stops[upper])
            return CGColor(red: c0[0] + (c1[0] - c0[0]) * t, green: c0[1] + (c1[1] - c0[1]) * t,
                           blue: c0[2] + (c1[2] - c0[2]) * t, alpha: 1)
        }
        let gradient = CGGradient(colorsSpace: nil, colors: [mix(\.2), mix(\.1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        if a < -12 {
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.8))
            for k in 0 ..< 14 {
                let x = CGFloat((k * 37) % 157) + 2, y = horizon + 8 + CGFloat((k * 23) % 40)
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        if a > -3 {
            let x = w * CGFloat(sun.azimuth / 360), y = horizon + CGFloat(a / 90) * (h - horizon)
            ctx.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.7, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
        }

        let light = CGFloat(min(max((a + 18) / 33, 0), 1))
        for (layer, base) in [(0, 0.55), (1, 0.75)] as [(Int, CGFloat)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            for x in stride(from: 0, through: w, by: 2) {
                let phase = Double(x) / Double(w) * .pi * (layer == 0 ? 2.2 : 3.1) + Double(layer)
                path.addLine(to: CGPoint(x: x, y: horizon * (layer == 0 ? 1.05 : 0.7) + CGFloat(sin(phase)) * 7))
            }
            path.addLine(to: CGPoint(x: w, y: 0))
            path.closeSubpath()
            let k = (0.12 + 0.88 * light) * base
            ctx.setFillColor(CGColor(red: 0.95 * k, green: 0.62 * k, blue: 0.35 * k, alpha: 1))
            ctx.addPath(path)
            ctx.fillPath()
        }
        return ctx.makeImage()!
    }
}
