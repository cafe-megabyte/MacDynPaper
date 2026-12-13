import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MacDynPaperKit

/// 16 small images with the sun positions of Apple's Mojave wallpaper (`mdp fixture`).
let fixture = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/SolarSample.heic")

func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mdp-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

let mojavePoints: [SolarPoint] = [
    (0, -0.343, 270.933), (1, -10.240, 81.776), (2, -4.248, 86.335), (3, 1.389, 90.813),
    (4, 7.167, 95.307), (5, 13.086, 99.921), (6, 40.416, 129.187), (7, 53.433, 182.233),
    (8, 38.793, 233.552), (9, 11.089, 261.872), (10, 5.185, 266.443), (11, -6.248, 275.442),
    (12, -12.208, 280.070), (13, -39.489, 309.419), (14, -52.753, 2.175), (15, -38.047, 53.509),
].map { SolarPoint(altitude: $0.1, azimuth: $0.2, index: $0.0) }

@Suite struct ImportTests {
    @Test func mojaveFit() throws {
        let fit = try #require(SunPathFit(points: mojavePoints.map(\.position)))
        #expect(abs(fit.latitude - 37.0) < 0.2)
        #expect(abs(fit.declination - 0.34) < 0.1)
        #expect(fit.rms < 0.3)
        // #14 is just after solar midnight, #7 just after noon.
        #expect(fit.hourAngles[14] < -170)
        #expect(fit.hourAngles[7] > 0 && fit.hourAngles[7] < 3)
    }

    @Test func mojaveOrder() throws {
        let result = try Importer.phases(for: .solar(appearance: Appearance(light: 0, dark: 15), points: mojavePoints),
                                         imageCount: 16)
        #expect(!result.usedFallback)
        let order = result.items.sorted { $0.phase < $1.phase }.map(\.index)
        #expect(order == [14, 15, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 0, 11, 12, 13])
        let rising = Set(result.items.filter { $0.phase.half == .rising }.map(\.index))
        #expect(rising == [14, 15, 1, 2, 3, 4, 5, 6])
    }

    @Test func mojaveReprojectionPreservesReferenceDay() throws {
        // Projecting onto the fitted reference day must reproduce the original altitudes.
        let result = try Importer.phases(for: .solar(appearance: nil, points: mojavePoints), imageCount: 16)
        let fit = try #require(result.fit)
        let mapper = try #require(PhaseMapper(minimum: fit.minimumAltitude, maximum: fit.maximumAltitude))
        for item in result.items {
            let original = mojavePoints.first { $0.index == item.index }!.position.altitude
            let clamped = min(max(original, fit.minimumAltitude), fit.maximumAltitude)
            #expect(abs(mapper.altitude(forLevel: item.phase.level) - clamped) < 1e-6)
        }
    }

    @Test func aprAndH24() throws {
        let apr = try Importer.phases(for: .apr(Appearance(light: 0, dark: 1)), imageCount: 2)
        #expect(apr.items.map(\.phase) == [.noon, .midnight])

        let points = (0 ..< 8).map { TimePoint(time: Double($0) / 8, index: $0) }
        let h24 = try Importer.phases(for: .h24(appearance: nil, points: points), imageCount: 8)
        let order = h24.items.sorted { $0.phase < $1.phase }.map(\.index)
        #expect(order == Array(0 ..< 8))
        #expect(h24.items[4].phase.level == 90)
    }

    @Test func fallbackForHandMadeMetadata() throws {
        let points = [
            SolarPoint(altitude: 10, azimuth: 120, index: 0),
            SolarPoint(altitude: 50, azimuth: 300, index: 1),
            SolarPoint(altitude: -30, azimuth: 10, index: 2),
            SolarPoint(altitude: 70, azimuth: 180, index: 3),
        ]
        let r = try Importer.phases(for: .solar(appearance: nil, points: points), imageCount: 4)
        #expect(r.usedFallback)
        #expect(r.items.first { $0.index == 3 }!.phase.level == 90)
    }

    @Test func referenceOutOfRangeThrows() {
        #expect(throws: (any Error).self) {
            try Importer.phases(for: .apr(Appearance(light: 0, dark: 5)), imageCount: 2)
        }
    }
}

@Suite struct DesktopMetadataTests {
    @Test func solarRoundTrip() throws {
        let base64 = DesktopMetadata.encodeSolar(appearance: Appearance(light: 0, dark: 15), points: mojavePoints)
        let decoded = try DesktopMetadata.decode(kind: .solar, base64: base64)
        #expect(decoded == .solar(appearance: Appearance(light: 0, dark: 15), points: mojavePoints))
    }

    @Test func xmpValueForms() {
        #expect(XMPPacket.value(of: "solar", in: #"<x apple_desktop:solar="abc"/>"#) == "abc")
        #expect(XMPPacket.value(of: "solar", in: "<apple_desktop:solar>abc</apple_desktop:solar>") == "abc")
        #expect(XMPPacket.value(of: "h24", in: #"<x apple_desktop:solar="abc"/>"#) == nil)
    }

    @Test func readsFixture() throws {
        let reader = try HEICReader(url: fixture)
        #expect(reader.imageCount == 16)
        #expect(reader.pixelSize(at: 0) == PixelSize(width: 160, height: 90))
        #expect(reader.desktopMetadata() == .solar(appearance: Appearance(light: 0, dark: 15), points: mojavePoints))
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/System/Library/Desktop Pictures/Sonoma.heic")))
    func readsSonomaApr() throws {
        let reader = try HEICReader(url: URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic"))
        #expect(reader.desktopMetadata() == .apr(Appearance(light: 0, dark: 1)))
    }
}

@Suite struct HEIFPatcherTests {
    static func imageIOSolar(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
              let data = CGImageMetadataCreateXMPData(meta, nil) as Data?,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return XMPPacket.value(of: "solar", in: text)
    }

    @Test func patchesFixtureInPlace() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("m.heic")
        try ProjectStore.cloneWritable(fixture, to: copy)
        let shifted = mojavePoints.map { SolarPoint(altitude: $0.position.altitude + 1.25, azimuth: $0.position.azimuth, index: $0.index) }
        let base64 = DesktopMetadata.encodeSolar(appearance: Appearance(light: 1, dark: 2), points: shifted)
        let strategy = try HEIFPatcher.replaceSolar(in: copy, with: base64)
        #expect(strategy == .inPlace)
        #expect(try HEICReader(url: copy).desktopMetadata() == .solar(appearance: Appearance(light: 1, dark: 2), points: shifted))
        #expect(Self.imageIOSolar(copy) == base64)
        // Image data untouched.
        #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.size] as? Int
                == FileManager.default.attributesOfItem(atPath: fixture.path)[.size] as? Int)
    }

    @Test func appendsWhenPaddingIsTooSmall() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("m.heic")
        try ProjectStore.cloneWritable(fixture, to: copy)
        let many = (0 ..< 200).map { SolarPoint(altitude: Double($0) / 3, azimuth: Double($0), index: $0 % 16) }
        let base64 = DesktopMetadata.encodeSolar(appearance: nil, points: many)
        #expect(try HEIFPatcher.replaceSolar(in: copy, with: base64) == .appended)
        #expect(try HEICReader(url: copy).desktopMetadata() == .solar(appearance: nil, points: many))
        #expect(Self.imageIOSolar(copy) == base64)
        #expect(try HEICReader(url: copy).imageCount == 16)
    }

    @Test func buildsAndPatchesImageIOFile() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("built.heic")
        let size = PixelSize(width: 64, height: 48)
        let points = (0 ..< 3).map { SolarPoint(altitude: Double($0 * 10), azimuth: Double(90 + $0 * 45), index: $0) }
        let initial = DesktopMetadata.encodeSolar(appearance: Appearance(light: 0, dark: 2), points: points)
        try HEICBuilder.build(to: url, count: 3, pixelSize: size, solarBase64: initial, image: { i in
            Self.solidImage(width: 80 + i * 10, height: 40, gray: CGFloat(i) / 3)
        })
        let reader = try HEICReader(url: url)
        #expect(reader.imageCount == 3)
        #expect(reader.pixelSize(at: 1) == size)
        #expect(reader.desktopMetadata() == .solar(appearance: Appearance(light: 0, dark: 2), points: points))

        // R4: the patcher must also work on files written by ImageIO.
        let moved = points.map { SolarPoint(altitude: $0.position.altitude - 3.5, azimuth: $0.position.azimuth + 1, index: $0.index) }
        let next = DesktopMetadata.encodeSolar(appearance: Appearance(light: 0, dark: 2), points: moved)
        let strategy = try HEIFPatcher.replaceSolar(in: url, with: next)
        print("ImageIO file patch strategy:", strategy)
        #expect(try HEICReader(url: url).desktopMetadata() == .solar(appearance: Appearance(light: 0, dark: 2), points: moved))
        #expect(Self.imageIOSolar(url) == next)
    }

    static func solidImage(width: Int, height: Int, gray: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }
}

@Suite struct ProjectStoreTests {
    @Test func importAndProject() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(root: dir)
        let (project, result) = try store.importWallpaper(from: fixture, name: "Mojave")
        #expect(result.kind == .solar)
        #expect(project.entries.count == 16)
        #expect(project.masterIsCurrent)
        #expect(project.effectiveLightEntry?.masterIndex == 0)
        #expect(project.effectiveDarkEntry?.masterIndex == 15)
        // Every imported entry remembers the stored sun position.
        for entry in project.entries {
            let point = mojavePoints.first { $0.index == entry.masterIndex }!.position
            #expect(entry.original == .sun(altitude: point.altitude, azimuth: point.azimuth))
        }

        let updater = WallpaperUpdater(store: store)
        let output = try updater.makeOutput(for: project, at: munich, model: .timeZoneMeridian, date: utc(2026, 12, 4, 12))
        // Two positions per display interval don't fit into the original XMP block.
        #expect(output.strategy == "appended")
        guard case let .solar(_, points) = try HEICReader(url: output.url).desktopMetadata() else {
            Issue.record("no metadata"); return
        }
        // Every point lies on today's real sun path.
        let day = output.projection.day
        for item in output.projection.items {
            let real = SolarCalculator.position(at: item.time, coordinate: munich)
            #expect(abs(real.altitude - item.position.altitude) < 1e-9)
            #expect(day.contains(item.time) || item.time == day.end)
        }
        // The written positions are the projection's, and every image has some.
        #expect(points == output.projection.points)
        #expect(Set(points.map(\.index)) == Set(0 ..< 16))
        // The source and the master stay byte-identical to the original.
        #expect(FileManager.default.contentsEqual(atPath: fixture.path, andPath: store.masterURL(for: project.id).path))
    }
}

@Suite struct ResetTests {
    let dir: URL
    let store: ProjectStore
    let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)

    init() throws {
        dir = try tempDirectory()
        store = ProjectStore(root: dir)
    }

    func png(_ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, HEIFPatcherTests.solidImage(width: 160, height: 90, gray: 0.5), nil)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    /// The same apart from the revision, which every change increments.
    func expectSame(_ a: WallpaperProject, _ b: WallpaperProject) {
        var a = a
        a.revision = b.revision
        #expect(a == b)
    }

    @Test func wholeWallpaper() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let (created, _) = try store.importWallpaper(from: fixture, name: "Mojave")
        let imported = try store.load(created.id)
        #expect(try store.importStandard(of: imported).reset(imported) == imported)
        #expect(try store.resetToStandard(in: imported.id, day: day).revision == imported.revision)

        let (a, b) = (imported.entries[3], imported.entries[5])
        _ = try store.update(imported.id) {
            $0.entries[3].phase = SolarPhase(half: .setting, level: 12)
            $0.lightEntryID = b.id
            $0.darkEntryID = nil
        }
        _ = try store.replaceImage(of: b.id, with: png("new.png"), in: imported.id)
        // Twice: the first replacement's file is gone, the imported image is still known.
        _ = try store.replaceImage(of: b.id, with: png("newer.png"), in: imported.id)
        let built = try store.rebuildMaster(imported.id)
        #expect(built.entry(a.id)?.phase != a.phase && built.entry(b.id)?.source != b.source)

        let reset = try store.resetToStandard(in: imported.id, day: day)
        expectSame(reset, imported)
        expectSame(try store.load(imported.id), imported)
        #expect(FileManager.default.contentsEqual(atPath: fixture.path, andPath: store.masterURL(for: imported.id).path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory(for: imported.id).path).isEmpty)
    }

    @Test func deletedAndAddedImagesStay() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let (imported, _) = try store.importWallpaper(from: fixture, name: "Mojave")
        let light = try #require(imported.lightEntryID)
        _ = try store.removeEntry(light, from: imported.id)
        let added = try #require(try store.addImages([png("added.png")], to: imported.id, day: day).entries.last)
        let moved = imported.entries[4]
        let before = try store.update(imported.id) {
            let i = $0.entries.firstIndex { $0.id == moved.id }!
            $0.entries[i].phase = SolarPhase(half: .setting, level: 12)
        }
        #expect(try store.importStandard(of: before).reset(added.id, in: before) == before)

        let reset = try store.resetToStandard(in: imported.id, day: day)
        #expect(reset.entry(light) == nil && reset.lightEntryID == nil)
        #expect(reset.entry(added.id) == added)
        #expect(reset.entry(moved.id) == moved)
        #expect(!reset.masterIsCurrent)
    }

    @Test func singleImage() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let (imported, _) = try store.importWallpaper(from: fixture, name: "Mojave")
        let (a, b) = (imported.entries[3], imported.entries[5])
        let other = SolarPhase(half: .setting, level: 12)
        _ = try store.update(imported.id) {
            $0.entries[3].phase = other
            $0.entries[5].phase = a.phase
            $0.lightEntryID = b.id
        }
        // b now sits at a's default time.
        #expect(throws: PhaseRules.EditError.tooClose(to: b.id)) {
            try store.resetToStandard(a.id, in: imported.id, day: day)
        }
        // Resetting b leaves a alone and gives light mode back to its default image.
        let first = try store.resetToStandard(b.id, in: imported.id, day: day)
        #expect(first.entry(b.id) == b && first.entry(a.id)?.phase == other)
        #expect(first.lightEntryID == imported.lightEntryID)
        expectSame(try store.resetToStandard(a.id, in: imported.id, day: day), imported)
    }

    /// `apr` images carry no original timing, so only `importedIndex` identifies a replaced one.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/System/Library/Desktop Pictures/Sonoma.heic")))
    func replacedAppearanceImage() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let (imported, _) = try store.importWallpaper(from: URL(fileURLWithPath: "/System/Library/Desktop Pictures/Sonoma.heic"), name: "Sonoma")
        _ = try store.replaceImage(of: imported.entries[1].id, with: png("new.png"), in: imported.id)
        expectSame(try store.resetToStandard(imported.entries[1].id, in: imported.id, day: day), imported)
    }

    @Test func ownWallpaperOnlyResetsLightAndDark() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let empty = try store.createEmpty(name: "Mine")
        let own = try store.addImages([png("1.png"), png("2.png")], to: empty.id, day: day)
        _ = try store.update(own.id) { $0.lightEntryID = own.entries[1].id }
        expectSame(try store.resetToStandard(in: own.id, day: day), own)
    }
}

/// The project can be edited while its master is being encoded (PLAN §8.1).
@Suite struct RebuildTests {
    let dir: URL
    let store: ProjectStore
    let project: WallpaperProject

    /// An imported wallpaper with one replaced image, so the master needs a rebuild.
    init() throws {
        dir = try tempDirectory()
        store = ProjectStore(root: dir)
        let (imported, _) = try store.importWallpaper(from: fixture, name: "Mojave")
        project = try store.replaceImage(of: imported.entries[0].id, with: Self.png(in: dir), in: imported.id)
    }

    static func png(in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("\(UUID().uuidString).png")
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, HEIFPatcherTests.solidImage(width: 160, height: 90, gray: 0.5), nil)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    /// Rebuilds and runs `edit` after the first image was encoded.
    func rebuild(during edit: () throws -> Void) throws -> WallpaperProject {
        var pending = true
        var failure: Error?
        let result = try store.rebuildMaster(project.id) { _, _ in
            guard pending else { return }
            pending = false
            do { try edit() } catch { failure = error }
        }
        if let failure { throw failure }
        #expect(!pending)
        #expect(try store.load(project.id) == result)
        let files = try FileManager.default.contentsOfDirectory(atPath: store.masterURL(for: project.id).deletingLastPathComponent().path)
        #expect(files == ["master.heic"])
        return result
    }

    @Test func editsDuringTheBuildSurvive() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let (moved, light, deleted) = (project.entries[3].id, project.entries[5].id, project.entries[7].id)
        let phase = SolarPhase(half: .setting, level: 12)
        let result = try rebuild {
            _ = try store.update(project.id) {
                $0.name = "Renamed"
                $0.entries[3].phase = phase
                $0.lightEntryID = light
            }
            _ = try store.removeEntry(deleted, from: project.id)
        }
        #expect(result.name == "Renamed" && result.lightEntryID == light)
        #expect(result.entry(moved)?.phase == phase)
        #expect(result.entry(deleted) == nil && result.entries.count == 15)
        // The new master still fits: it only has one image too many.
        #expect(result.masterIsCurrent)
        #expect(Set(result.entries.compactMap(\.masterIndex)).count == 15)
        #expect(result.revision > project.revision + 2)
    }

    @Test func imagesChangedDuringTheBuildNeedAnother() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let replaced = project.entries[4]
        let result = try rebuild {
            _ = try store.addImages([Self.png(in: dir)], to: project.id, day: day)
            _ = try store.replaceImage(of: replaced.id, with: Self.png(in: dir), in: project.id)
        }
        #expect(result.entries.count == 17)
        #expect(result.entry(replaced.id)?.source != replaced.source)
        #expect(!result.masterIsCurrent)

        let again = try store.rebuildMaster(project.id)
        #expect(again.masterIsCurrent)
        #expect(try HEICReader(url: store.masterURL(for: project.id)).imageCount == 17)
    }

    /// The replaced image comes after the first one, so its file is gone when it is its turn.
    @Test func deletedFileDuringTheBuildNeedsAnother() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let replaced = project.entries[0].id
        #expect(project.sortedEntries.first?.id != replaced)
        let result = try rebuild { _ = try store.removeEntry(replaced, from: project.id) }
        #expect(result.entry(replaced) == nil && !result.masterIsCurrent)
        #expect(try store.rebuildMaster(project.id).masterIsCurrent)
    }

    /// Without an edit to explain it, a failed build is an error.
    @Test func unreadableImageFailsTheBuild() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.removeItem(at: store.sourceURL(of: project.entries[0], in: project.id).url)
        #expect(throws: (any Error).self) { try store.rebuildMaster(project.id) }
        #expect(try store.load(project.id) == project)
    }

    @Test func resetDuringTheBuildWins() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = try rebuild { _ = try store.resetToStandard(in: project.id, day: nil) }
        #expect(result.masterIsCurrent)
        #expect(result.entries.allSatisfy { $0.source == .imported(index: $0.masterIndex!) })
        #expect(FileManager.default.contentsEqual(atPath: fixture.path, andPath: store.masterURL(for: project.id).path))
    }
}

@Suite struct PreviewImageTests {
    @Test func showsTheEntrysImage() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(root: dir)
        let (project, _) = try store.importWallpaper(from: fixture, name: "Mojave")
        for entry in project.entries {
            let image = try #require(store.previewImage(for: entry, in: project.id))
            // Small images are not enlarged.
            #expect(image.width == 160 && image.height == 90)
        }
        let reader = try HEICReader(url: fixture)
        #expect(reader.image(at: 3, maxPixelSize: 80)?.width == 80)
        #expect(reader.image(at: 99, maxPixelSize: 80) == nil)
    }
}

@Suite struct TakenNameTests {
    func files(_ paths: String...) -> [URL] { paths.map { URL(fileURLWithPath: $0) } }

    @Test func findsTakenNames() {
        let dropped = files("/a/Mojave.heic", "/a/Alps.heic", "/b/alps.HEIC", "/a/mojave 2.heic")
        // "alps" repeats a name from the same list.
        #expect(Importer.filesWithTakenNames(dropped, existing: ["mojave", "Mine"]) == [dropped[0], dropped[2]])
        #expect(Importer.filesWithTakenNames(files("/a/Mojave.heic"), existing: []).isEmpty)
    }

    /// File names may come decomposed (“u” + “¨”), typed names are composed.
    @Test func ignoresUnicodeForm() {
        #expect(Importer.filesWithTakenNames(files("/a/Mu\u{308}nchen.heic"), existing: ["M\u{FC}nchen"]).count == 1)
    }
}

@Suite struct FavoriteTests {
    @Test func favoriteIsStoredAndNotDuplicated() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(root: dir)
        var project = try store.createEmpty(name: "Mine")
        // Not stored, so manifests written before favorites existed look the same and load.
        #expect(try !String(contentsOf: store.manifestURL(for: project.id), encoding: .utf8).contains("favorite"))
        #expect(try !store.load(project.id).isFavorite)

        project.isFavorite = true
        try store.save(project)
        #expect(try store.load(project.id).isFavorite)
        #expect(try !store.duplicate(project.id, name: "Copy").isFavorite)
    }
}

@Suite struct DropTests {
    @Test func scanSortsDynamicAndSingleImagesRecursively() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sub = dir.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture, to: sub.appendingPathComponent("dyn.heic"))
        let png = dir.appendingPathComponent("a/single.png")
        let image = HEIFPatcherTests.solidImage(width: 8, height: 8, gray: 0.5)
        let dest = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        try Data("x".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        try Data("x".utf8).write(to: dir.appendingPathComponent(".hidden.png"))

        let scan = ImageScan.scan([dir])
        #expect(scan.containsFolder)
        #expect(scan.dynamic.map(\.lastPathComponent) == ["dyn.heic"])
        #expect(scan.single.map(\.lastPathComponent) == ["single.png"])

        let direct = ImageScan.scan([png])
        #expect(!direct.containsFolder && direct.single.count == 1 && direct.dynamic.isEmpty)
    }

    @Test func extractKeepsPhasesAndBuilds() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(root: dir)
        let empty = try store.createEmpty(name: "Mine")
        let day = SolarDay.containing(utc(2026, 12, 4, 12), at: munich)
        let project = try store.extractImages(from: fixture, into: empty.id, day: day)
        #expect(project.entries.count == 16)
        #expect(project.pixelSize == PixelSize(width: 160, height: 90))
        #expect(project.entries.allSatisfy { if case .fileImage(_, _) = $0.source { true } else { false } })
        #expect(project.entries.allSatisfy { $0.original == nil })
        // Same phases as a regular import of the same file.
        let imported = try Importer.phases(for: try #require(try HEICReader(url: fixture).desktopMetadata()), imageCount: 16)
        for entry in project.entries {
            guard case let .fileImage(_, index) = entry.source else { continue }
            #expect(entry.phase == imported.items.first { $0.index == index }!.phase)
        }
        let built = try store.rebuildMaster(project.id)
        #expect(built.masterIsCurrent)
        #expect(try HEICReader(url: store.masterURL(for: project.id)).imageCount == 16)

        // A second extraction collides everywhere and must not stack images on each other.
        let twice = try store.extractImages(from: fixture, into: project.id, day: day)
        #expect(twice.entries.count == 32)
        let times = twice.entries.compactMap { day.time(for: $0.phase) }.sorted()
        let added = Set(twice.entries.map(\.id)).subtracting(project.entries.map(\.id))
        for entry in twice.entries where added.contains(entry.id) {
            let t = try #require(day.time(for: entry.phase))
            let neighbours = project.entries.compactMap { day.time(for: $0.phase) }
            #expect(neighbours.allSatisfy { abs($0.timeIntervalSince(t)) >= PhaseRules.minimumSpacing })
        }
        #expect(times.count == 32)
    }
}

@Suite struct CurrentImageTests {
    @Test func nearestTimeIsCurrent() throws {
        var project = WallpaperProject(name: "p")
        let noon = ImageEntry(source: .file(name: "a"), phase: .noon)
        let night = ImageEntry(source: .file(name: "b"), phase: .midnight)
        let morning = ImageEntry(source: .file(name: "c"), phase: SolarPhase(half: .rising, level: 0))
        project.entries = [noon, night, morning]
        let day = SolarDay.containing(utc(2026, 6, 21, 12), at: munich)
        let r = try #require(Projector.project(project, on: day))
        #expect(r.currentEntryID(at: day.noon) == noon.id)
        #expect(r.currentEntryID(at: day.start.addingTimeInterval(60)) == night.id)
        let sunrise = try #require(r.item(for: morning.id)).time
        #expect(r.currentEntryID(at: sunrise.addingTimeInterval(600)) == morning.id)
        #expect(r.currentEntryID(at: day.end.addingTimeInterval(3_600)) == nil)
    }
}

/// The written metadata, evaluated the way macOS does (`MacOSSun`, with and without the
/// location), shows each image exactly during its display interval: from halfway after the
/// previous time to halfway before the next.
@Suite struct MacOSProjectionTests {
    static let berlin = TimeZone(identifier: "Europe/Berlin")!

    static func builtProject() -> WallpaperProject {
        var project = WallpaperProject(name: "p")
        let phases: [SolarPhase] = [
            .midnight, SolarPhase(half: .rising, level: -40), SolarPhase(half: .rising, level: -10),
            SolarPhase(half: .rising, level: 0), SolarPhase(half: .rising, level: 20), .noon,
            SolarPhase(half: .setting, level: 30), SolarPhase(half: .setting, level: 2),
            SolarPhase(half: .setting, level: -8), SolarPhase(half: .setting, level: -50),
        ]
        project.entries = phases.enumerated().map { i, phase in
            var e = ImageEntry(source: .imported(index: i), phase: phase)
            e.masterIndex = i
            return e
        }
        project.masterIsCurrent = true
        return project
    }

    @Test(arguments: [(2026, 12, 5), (2026, 3, 20), (2026, 6, 21), (2026, 9, 23)], [false, true])
    func macOSShowsEachImageAtItsTime(_ date: (Int, Int, Int), withLocation: Bool) throws {
        let project = Self.builtProject()
        let day = SolarDay.containing(utc(date.0, date.1, date.2, 12), at: munich)
        let model: MacOSSun.Model = withLocation ? .location(munich) : .timeZoneMeridian
        let r = try #require(Projector.project(project, on: day, model: model, timeZone: Self.berlin))
        #expect(r.solarBase64 != nil)
        let positions = r.points.map(\.position)
        let byIndex = Dictionary(uniqueKeysWithValues: project.entries.map { ($0.masterIndex!, $0.id) })
        let borders = r.items.indices.map { k -> Date in
            let a = r.items[k].time, b = r.items[(k + 1) % r.items.count].time
            let next = k + 1 < r.items.count ? b : b.addingTimeInterval(day.end.timeIntervalSince(day.start))
            return a.addingTimeInterval(next.timeIntervalSince(a) / 2)
        }
        let length = day.end.timeIntervalSince(day.start)
        var t = day.start
        var mismatches = 0
        while t < day.end {
            let near = borders.contains { b in
                let d = abs(b.timeIntervalSince(t)).truncatingRemainder(dividingBy: length)
                return min(d, length - d) < 30
            }
            let sun = MacOSSun.position(at: t, model: model, timeZone: Self.berlin)
            let shown = byIndex[r.points[try #require(MacOSSun.select(positions, sun: sun))].index]
            if !near && shown != r.currentEntryID(at: t) { mismatches += 1 }
            t = t.addingTimeInterval(60)
        }
        #expect(mismatches == 0)
    }
}
