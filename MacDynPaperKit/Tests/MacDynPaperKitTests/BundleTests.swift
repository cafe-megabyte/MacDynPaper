import AppKit
import Testing
@testable import MacDynPaperKit

/// Exporting and importing `.dynpaper` bundles (PLAN §16).
@Suite struct BundleTests {
    let dir: URL
    /// The exporting and the importing Mac.
    let here: ProjectStore, there: ProjectStore

    init() throws {
        dir = try tempDirectory()
        here = ProjectStore(root: dir.appendingPathComponent("here"))
        there = ProjectStore(root: dir.appendingPathComponent("there"))
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: dir) }

    /// What has to survive the transfer.
    private func expectSame(_ a: WallpaperProject, _ b: WallpaperProject) {
        func essence(_ p: WallpaperProject) -> WallpaperProject {
            var p = p
            p.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            p.revision = 0
            p.isFavorite = false
            p.masterIsCurrent = false
            for i in p.entries.indices { p.entries[i].masterIndex = nil }
            return p
        }
        #expect(essence(a) == essence(b))
    }

    @Test func changedTimesSurviveWithoutEncoding() throws {
        defer { cleanUp() }
        let (imported, _) = try here.importWallpaper(from: fixture, name: "Desert")
        _ = try here.removeEntry(imported.entries[9].id, from: imported.id)
        let project = try here.update(imported.id) {
            $0.entries[3].phase = SolarPhase(half: .setting, level: 12)
            $0.lightEntryID = $0.entries[5].id
            $0.darkEntryID = $0.entries[2].id
            $0.isFavorite = true
        }
        let file = try here.exportBundle(of: project.id, into: dir)
        #expect(file.lastPathComponent == "Desert.dynpaper")
        // The master would double the size and can be made again.
        #expect(!FileManager.default.fileExists(atPath: file.appendingPathComponent("Build").path))

        let copy = try there.importBundle(from: file)
        expectSame(copy, project)
        #expect(copy.id != project.id && !copy.isFavorite)
        #expect(copy.masterIsCurrent)
        #expect(try there.load(copy.id) == copy)
        #expect(try HEICReader(url: there.masterURL(for: copy.id)).imageCount == 16)
        // It can still go back to its default.
        #expect(try there.importStandard(of: copy).reset(copy) != copy)
    }

    @Test func ownImagesSurvive() throws {
        defer { cleanUp() }
        let (imported, _) = try here.importWallpaper(from: fixture, name: "Mixed")
        let image = try RebuildTests.png(in: dir)
        _ = try here.addImages([image], to: imported.id, day: nil)
        _ = try here.extractImages(from: fixture, into: imported.id, day: nil)
        let project = try here.replaceImage(of: imported.entries[0].id, with: image, in: imported.id)

        let copy = try there.importBundle(from: here.exportBundle(of: project.id, into: dir))
        expectSame(copy, project)
        #expect(!copy.masterIsCurrent)
        let built = try there.rebuildMaster(copy.id)
        #expect(built.masterIsCurrent && built.entries.count == 33)
        for entry in copy.entries {
            let (a, b) = (here.sourceURL(of: entry, in: project.id), there.sourceURL(of: entry, in: copy.id))
            #expect(a.index == b.index)
            #expect(FileManager.default.contentsEqual(atPath: a.url.path, andPath: b.url.path))
        }
    }

    @Test func sameWallpaperCanBeImportedTwice() throws {
        defer { cleanUp() }
        let (project, _) = try here.importWallpaper(from: fixture, name: "Twice")
        let file = try here.exportBundle(of: project.id, into: dir)
        _ = try here.importBundle(from: file)
        #expect(here.listProjects().map(\.name) == ["Twice", "Twice"])
        #expect(Importer.filesWithTakenNames([file], existing: here.listProjects().map(\.name)) == [file])
    }

    @Test func emptyWallpaperIsNotExported() throws {
        defer { cleanUp() }
        let empty = try here.createEmpty(name: "Empty")
        #expect(throws: ProjectStore.StoreError.self) { try here.exportBundle(of: empty.id, into: dir) }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Empty.dynpaper").path))
    }

    @Test func names() throws {
        defer { cleanUp() }
        let (project, _) = try here.importWallpaper(from: fixture, name: "Sea/Sky: ä")
        let first = try here.exportBundle(of: project.id, into: dir)
        let second = try here.exportBundle(of: project.id, into: dir)
        #expect(first.lastPathComponent == "Sea-Sky- ä.dynpaper")
        #expect(second.lastPathComponent == "Sea-Sky- ä 2.dynpaper")
        #expect(Importer.name(for: first) == "Sea/Sky: ä")
        // Renamed in the Finder: the new name counts.
        #expect(Importer.name(for: second) == "Sea-Sky- ä 2")
        #expect(ProjectBundle.fileName(for: ".hidden") == "-hidden")
        #expect(ProjectBundle.fileName(for: String(repeating: "ü", count: 300)).utf8.count <= 230)
    }

    @Test func scanFindsBundles() throws {
        defer { cleanUp() }
        let (project, _) = try here.importWallpaper(from: fixture, name: "B")
        let folder = dir.appendingPathComponent("drop/sub")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let nested = try here.exportBundle(of: project.id, into: folder)
        try FileManager.default.copyItem(at: fixture, to: folder.appendingPathComponent("A.heic"))

        // The images inside the bundle are not found as images.
        let scan = ImageScan.scan([dir.appendingPathComponent("drop")])
        #expect(scan.bundles.map(\.lastPathComponent) == ["B.dynpaper"])
        #expect(scan.wallpapers.map(\.lastPathComponent) == ["A.heic", "B.dynpaper"])
        #expect(scan.single.isEmpty && scan.unreadable.isEmpty)
        #expect(ImageScan.scan([nested]).bundles == [nested])
    }

    // MARK: - Damaged or malicious files

    /// Exports a wallpaper with one added image, changes the bundle and expects a refusal that
    /// leaves nothing behind.
    private func expectRefusal(_ change: (URL, inout String) throws -> Void) throws {
        let project = try here.createEmpty(name: "Bad \(UUID().uuidString)")
        _ = try here.addImages([RebuildTests.png(in: dir), RebuildTests.png(in: dir)], to: project.id, day: nil)
        let file = try here.exportBundle(of: project.id, into: dir)
        let manifest = file.appendingPathComponent("project.json")
        var json = try String(contentsOf: manifest, encoding: .utf8)
        try change(file, &json)
        if FileManager.default.fileExists(atPath: manifest.path) { try json.write(to: manifest, atomically: true, encoding: .utf8) }
        #expect(throws: ProjectBundle.BundleError.self) { try there.importBundle(from: file) }
        #expect((try? FileManager.default.contentsOfDirectory(atPath: there.projectsDirectory.path))?.isEmpty ?? true)
    }

    @Test func refusesDamagedBundles() throws {
        defer { cleanUp() }
        let fm = FileManager.default
        func images(_ file: URL) throws -> [URL] {
            try fm.contentsOfDirectory(at: file.appendingPathComponent("Images"), includingPropertiesForKeys: nil)
        }
        try expectRefusal { file, _ in try fm.removeItem(at: file.appendingPathComponent("project.json")) }
        try expectRefusal { _, json in json = "{}" }
        try expectRefusal { file, _ in try fm.removeItem(at: images(file)[0]) }
        try expectRefusal { file, _ in try Data("no image".utf8).write(to: images(file)[0]) }
        try expectRefusal { _, json in json.replace("\"level\" : 90", with: "\"level\" : 1e300") }
        try expectRefusal { _, json in json.replace("\"width\" : 160", with: "\"width\" : 2000000000") }
        // Same ID twice.
        try expectRefusal { _, json in
            let ids = try JSONDecoder().decode(WallpaperProject.self, from: Data(json.utf8)).entries.map(\.id.uuidString)
            json.replace(ids[0], with: ids[1])
        }
    }

    @Test func refusesFilesOutsideTheBundle() throws {
        defer { cleanUp() }
        let fm = FileManager.default
        let outside = try RebuildTests.png(in: dir)
        // By path.
        try expectRefusal { file, json in
            let name = try fm.contentsOfDirectory(atPath: file.appendingPathComponent("Images").path)[0]
            json.replace(name, with: "../../\(outside.lastPathComponent)")
        }
        // By symbolic link: the file, then the whole folder.
        try expectRefusal { file, _ in
            let image = try fm.contentsOfDirectory(at: file.appendingPathComponent("Images"), includingPropertiesForKeys: nil)[0]
            try fm.removeItem(at: image)
            try fm.createSymbolicLink(at: image, withDestinationURL: outside)
        }
        try expectRefusal { file, _ in
            let images = file.appendingPathComponent("Images")
            let moved = dir.appendingPathComponent(UUID().uuidString)
            try fm.moveItem(at: images, to: moved)
            try fm.createSymbolicLink(at: images, withDestinationURL: moved)
        }
    }

    // MARK: - Icon

    /// macOS shows the light image in light mode and the dark one in dark mode, also for a
    /// copy. (A zip archive loses the icon; then the thumbnail extension draws it.)
    @Test func iconFollowsAppearance() throws {
        defer { cleanUp() }
        let project = try here.createEmpty(name: "Icon")
        let images = try [1.0, 0.0].map { gray in
            let url = dir.appendingPathComponent("\(gray == 1 ? "a" : "b").png")
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, HEIFPatcherTests.solidImage(width: 160, height: 90, gray: gray), nil)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }
        _ = try here.addImages(images, to: project.id, day: nil)
        let file = try here.exportBundle(of: project.id, into: dir)

        let copy = dir.appendingPathComponent("Copy.dynpaper")
        try FileManager.default.copyItem(at: file, to: copy)
        for bundle in [file, copy] {
            #expect(try brightness(ofIconAt: bundle, .aqua) > 0.9)
            #expect(try brightness(ofIconAt: bundle, .darkAqua) < 0.1)
        }
    }

    private func brightness(ofIconAt url: URL, _ appearance: NSAppearance.Name) throws -> CGFloat {
        var result: CGFloat?
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            var rect = NSRect(x: 0, y: 0, width: 256, height: 256)
            guard let image = NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
            let color = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)
            result = color?.usingColorSpace(.sRGB)?.brightnessComponent
        }
        return try #require(result)
    }
}
