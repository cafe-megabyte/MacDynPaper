import Foundation
import Testing
@testable import MacDynPaperKit

/// Cleaning up macOS' wallpaper cache (PLAN §19).
@Suite final class WallpaperCacheTests {
    let fm = FileManager.default
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent("WallpaperCacheTests-\(UUID().uuidString)", isDirectory: true)
    let outputs = URL(fileURLWithPath: "/Users/admin/Library/Application Support/MacDynPaper/Output", isDirectory: true)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 24 * 3_600

    init() throws { try fm.createDirectory(at: cache, withIntermediateDirectories: true) }
    deinit {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cache.path)
        try? fm.removeItem(at: cache)
    }

    @discardableResult
    func addEntry(of output: String, index: Int = 0) throws -> String {
        let name = "\(WallpaperCacheCleaner.key(for: outputs.appendingPathComponent(output)))-3456-1868-\(index)-41c8746b389c5b08.bmp"
        try Data(count: 10).write(to: cache.appendingPathComponent(name))
        return name
    }

    func contents() throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: cache.path)) }

    /// A name macOS 27.3.1 gave to an entry.
    @Test func keyIsTheOneOfMacOS() {
        let output = outputs.appendingPathComponent("4F36E496-D316-4E1B-8735-5E1A4E62C0F3.heic")
        #expect(WallpaperCacheCleaner.key(for: output) == "62bad2869cb26a49966677afca2a15c91b8a14df7216665ce722441a1b05620c")
    }

    @Test func deletesOnlyTheGivenOutputs() throws {
        try addEntry(of: "old.heic", index: 1)
        try addEntry(of: "old.heic", index: 2)
        let current = try addEntry(of: "current.heic")
        try Data(#"{"version":3}"#.utf8).write(to: cache.appendingPathComponent("cacheVersion.db"))

        let result = try WallpaperCacheCleaner(directory: cache).clean(["old.heic", "never-shown.heic"], in: outputs)
        #expect(result.removedFiles == 2 && result.removedBytes == 20)
        #expect(result.cleaned == ["old.heic", "never-shown.heic"])
        #expect(try contents() == [current, "cacheVersion.db"])
    }

    @Test func missingCacheIsClean() throws {
        let cleaner = WallpaperCacheCleaner(directory: cache.appendingPathComponent("missing"))
        #expect(try cleaner.clean(["old.heic"], in: outputs).cleaned == ["old.heic"])
    }

    @Test func reportsMissingPermission() throws {
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cache.path)
        #expect(throws: WallpaperCacheCleaner.CleanError.accessDenied) {
            try WallpaperCacheCleaner(directory: cache).clean(["old.heic"], in: outputs)
        }
    }

    @Test func keepsOutputsThatCouldNotBeDeleted() throws {
        try addEntry(of: "old.heic")
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: cache.path)
        #expect(try WallpaperCacheCleaner(directory: cache).clean(["old.heic"], in: outputs).cleaned.isEmpty)
    }

    @Test func currentAndPreviousOutputDoNotRetire() {
        var settings = AppSettings()
        for name in ["a", "b", "c", "d"] { settings.setCurrentOutput(name, at: now) }
        #expect(settings.currentOutputFile == "d" && settings.previousOutputFile == "c")
        #expect(settings.retiredOutputs.map(\.file) == ["a", "b"])
    }

    @Test func forgetsCleanedOutputsAfterAWeek() {
        var settings = AppSettings()
        for (name, age) in [("a", 0.0), ("b", 0.0), ("c", 9.0), ("d", 8.0), ("e", 1.0)] {
            settings.setCurrentOutput(name, at: now - age * day)
        }
        // a retired 9 days ago, b 8 days, c 1 day.
        settings.forgetRetiredOutputs(cleaned: ["a", "c"], at: now)
        #expect(settings.retiredOutputs.map(\.file) == ["b", "c"])
        settings.forgetRetiredOutputs(cleaned: ["b", "c"], at: now + 7 * day)
        #expect(settings.retiredOutputsStored == nil)
    }

    @Test func remembersNothingWhenOff() {
        var settings = AppSettings()
        #expect(settings.cleansWallpaperCache)
        settings.cleansWallpaperCache = false
        for name in ["a", "b", "c"] { settings.setCurrentOutput(name, at: now) }
        #expect(settings.retiredOutputs.isEmpty)
    }

    @Test func theListStaysLimited() {
        var settings = AppSettings()
        for i in 0 ..< AppSettings.maxRetiredOutputs + 10 { settings.setCurrentOutput("\(i)", at: now) }
        #expect(settings.retiredOutputs.count == AppSettings.maxRetiredOutputs)
        #expect(settings.retiredOutputs.last?.file == "\(AppSettings.maxRetiredOutputs + 7)")
    }
}
