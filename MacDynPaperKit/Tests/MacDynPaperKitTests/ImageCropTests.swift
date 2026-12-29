import CoreGraphics
import Foundation
import Testing
@testable import MacDynPaperKit

/// The part of a wallpaper that an iPhone shows.
@Suite struct ImageCropTests {
    let screen = CGSize(width: 1_320, height: 2_868)

    @Test func rectStaysInTheImage() {
        let image = CGSize(width: 5_120, height: 2_880)
        let middle = ImageCrop.centered.rect(in: image, for: screen)
        #expect(middle.height == 2_880 && abs(middle.midX - 2_560) < 0.001 && abs(middle.width - 1_325.5) < 0.1)
        let left = ImageCrop(x: 0, y: 0.9, zoom: 1)
        #expect(left.rect(in: image, for: screen).minX == 0 && left.rect(in: image, for: screen).minY == 0)
        #expect(left.normalized(in: image, for: screen).rect(in: image, for: screen) == left.rect(in: image, for: screen))
        let near = ImageCrop(x: 0.8, y: 0.5, zoom: 2).rect(in: image, for: screen)
        #expect(abs(near.height - 1_440) < 0.001 && abs(near.midX - 4_096) < 0.001)

        for crop in [ImageCrop(x: -1e300, y: 1e300, zoom: 1e300), ImageCrop(x: 7, y: -7, zoom: -3), ImageCrop(x: .nan, y: .infinity, zoom: .nan)] {
            for image in [image, CGSize(width: 100, height: 4_000), screen] {
                let rect = crop.rect(in: image, for: screen)
                #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= image.width + 0.001 && rect.maxY <= image.height + 0.001)
                #expect(abs(rect.width / rect.height - screen.width / screen.height) < 0.001)
            }
        }
    }

    /// Four colored quarters: a zoomed crop into one of them shows only its color.
    @Test func fillShowsTheChosenPart() throws {
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // From the top left: red, green, blue, white. The origin is at the bottom left.
        for (color, x, y) in [((1.0, 0.0, 0.0), 0, 100), ((0, 1, 0), 200, 100), ((0, 0, 1), 0, 0), ((1, 1, 1), 200, 0)] {
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            context.fill(CGRect(x: x, y: y, width: 200, height: 100))
        }
        let image = try #require(context.makeImage())
        func color(_ x: Double, _ y: Double) throws -> [UInt8] {
            let part = try #require(HEICBuilder.fill(image, to: PixelSize(width: 20, height: 40), crop: ImageCrop(x: x, y: y, zoom: 3)))
            #expect(part.width == 20 && part.height == 40)
            let data = try #require(part.dataProvider?.data) as Data
            let i = 20 * part.bytesPerRow + 10 * 4
            return Array(data[i ..< i + 3])
        }
        #expect(try color(0.2, 0.2) == [255, 0, 0])
        #expect(try color(0.8, 0.2) == [0, 255, 0])
        #expect(try color(0.2, 0.8) == [0, 0, 255])
        #expect(try color(0.8, 0.8) == [255, 255, 255])
    }

    /// The field is optional in the file and survives everything the Mac app does with a project.
    @Test func cropIsKept() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(root: dir.appendingPathComponent("a"))
        var project = try store.importWallpaper(from: fixture, name: "Desert").0
        #expect(try !String(contentsOf: store.manifestURL(for: project.id), encoding: .utf8).contains("phoneCrop"))
        #expect(try store.load(project.id).phoneCrop == nil)

        let crop = ImageCrop(x: 0.25, y: 0.5, zoom: 1.5)
        _ = try store.update(project.id) { $0.phoneCrop = crop }
        project = try store.update(project.id) { $0.name = "Renamed" }
        project = try store.removeEntry(project.entries[0].id, from: project.id)
        project = try store.addImages([fixture], to: project.id, day: nil)
        project = try store.resetToStandard(in: project.id, day: nil)
        project = try store.rebuildMaster(project.id)
        #expect(project.phoneCrop == crop)
        #expect(try store.duplicate(project.id, name: "Copy").phoneCrop == crop)
        let bundle = try store.exportBundle(of: project.id, into: dir)
        #expect(try ProjectStore(root: dir.appendingPathComponent("b")).importBundle(from: bundle).phoneCrop == crop)
    }

    /// What a Mac app without the field does: it decodes the rest and does not mind.
    @Test func olderVersionsIgnoreTheField() throws {
        struct OldProject: Codable { var id: UUID; var name: String; var entries: [ImageEntry]; var masterIsCurrent: Bool; var revision: Int }
        var project = WallpaperProject(name: "New")
        project.phoneCrop = .centered
        #expect(try ProjectStore.decoder.decode(OldProject.self, from: ProjectStore.encoder.encode(project)).name == "New")
    }

    @Test func publishingReusesUnchangedImages() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let projects = ProjectStore(root: dir.appendingPathComponent("app")), store = PosterStore(root: dir.appendingPathComponent("group"))
        var project = try projects.importWallpaper(from: fixture, name: "Desert").0
        let size = PixelSize(width: 66, height: 144)
        func publish() throws -> (made: Int, files: Set<String>) {
            var made = 0
            try store.publish(project, from: projects, size: size) { done, _ in made = done }
            return (made, Set(try store.wallpaper(project.id).files.values))
        }
        let first = try publish()
        #expect(first.made == 16)
        project = try projects.update(project.id) { $0.entries[3].phase = SolarPhase(half: .setting, level: 11) }
        let moved = try publish()
        #expect(moved.made == 0 && moved.files == first.files)
        #expect(try store.wallpaper(project.id).project == project)

        project = try projects.addImages([fixture], to: project.id, day: nil)
        let added = try publish()
        #expect(added.made == 1 && added.files.isSuperset(of: first.files))
        project = try projects.update(project.id) { $0.phoneCrop = ImageCrop(x: 0.1, y: 0.5, zoom: 1) }
        let cropped = try publish()
        #expect(cropped.made == 17 && cropped.files.isDisjoint(with: added.files))

        // Choice of a lock screen: its own wallpaper, or the default one once that is deleted.
        let other = try projects.importWallpaper(from: fixture, name: "Another").0
        try store.publish(other, from: projects, size: size)
        #expect(store.wallpapers().map(\.project.name) == ["Another", "Desert"])
        let settings = PosterSettings(coordinate: Coordinate(latitude: 48, longitude: 11), defaultWallpaperID: project.id)
        #expect(try store.wallpaper(chosen: other.id, settings).project.id == other.id)
        try store.removeWallpaper(other.id)
        try store.removeWallpaper(other.id)
        #expect(try store.wallpaper(chosen: other.id, settings).project.id == project.id)
        #expect(try store.wallpaper(chosen: nil, settings).project.id == project.id)
    }
}

/// The weather the iOS app hands to the poster (PLAN §17).
@Suite struct PosterWeatherTests {
    let munich = Coordinate(latitude: 48.14, longitude: 11.58)

    @Test func weatherMovesTheTimeline() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PosterStore(root: dir.appendingPathComponent("group"))
        let project = try ProjectStore(root: dir.appendingPathComponent("app")).importWallpaper(from: fixture, name: "Desert").0
        let now = try Date("2026-03-20T03:00:00Z", strategy: .iso8601)
        var settings = PosterSettings(coordinate: munich, defaultWallpaperID: project.id)
        settings.weather = WeatherSettings(source: .openMeteo)
        // Overcast for two days.
        let samples = (0 ..< 48).map { SkySample(date: now.addingTimeInterval(Double($0) * 3_600), observed: false, cloudCover: 1) }
        let weather = PosterWeather(settings: settings.weather,
                                    report: WeatherReport(source: .openMeteo, coordinate: munich, fetched: now, samples: samples))
        #expect(store.loadWeather() == nil)
        try store.save(weather)
        try store.save(settings)
        let loaded = try #require(store.loadWeather())
        #expect(try loaded == weather && store.loadSettings() == settings)

        let dimming = try #require(loaded.dimming(for: settings, now: now.addingTimeInterval(20 * 3_600)))
        let clear = try #require(settings.timeline(of: project, around: now))
        let cloudy = try #require(settings.timeline(of: project, around: now, dimming: dimming))
        // Around sunrise (about 5:20 UTC) every image comes later, at noon nothing moves.
        let sunrise = try Date("2026-03-20T05:20:00Z", strategy: .iso8601)
        let a = try #require(clear.slot(at: sunrise)), b = try #require(cloudy.slots.first { $0.entryID == a.entryID && $0.end > sunrise })
        #expect(b.end.timeIntervalSince(a.end) > 5 * 60)

        #expect(loaded.dimming(for: settings, now: now.addingTimeInterval(37 * 3_600)) == nil)
        var elsewhere = settings
        elsewhere.coordinate = Coordinate(latitude: 52.5, longitude: 13.4)
        #expect(loaded.dimming(for: elsewhere, now: now) == nil)
        var other = settings
        other.weather.source = .metNorway
        #expect(loaded.dimming(for: other, now: now) == nil)
        other.weather.source = .off
        #expect(other.weatherStored == nil && loaded.dimming(for: other, now: now) == nil)
        try store.save(nil as PosterWeather?)
        #expect(store.loadWeather() == nil)
    }

    /// Settings written by the first version have no weather.
    @Test func oldSettingsStillLoad() throws {
        let json = #"{"coordinate":{"latitude":48,"longitude":11},"defaultWallpaperID":"\#(UUID().uuidString)","showsDetails":true}"#
        let settings = try ProjectStore.decoder.decode(PosterSettings.self, from: Data(json.utf8))
        #expect(settings.showsDetails && settings.weather.source == .off)
    }
}
