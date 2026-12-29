import CoreGraphics
import Foundation
import Testing
@testable import MacDynPaperKit

/// What the iOS app and its poster share.
@Suite struct PosterTests {
    let munich = Coordinate(latitude: 48.14, longitude: 11.58)

    private func desert() throws -> (URL, ProjectStore, WallpaperProject) {
        let dir = try tempDirectory()
        let store = ProjectStore(root: dir.appendingPathComponent("app"))
        return (dir, store, try store.importWallpaper(from: fixture, name: "Desert").0)
    }

    @Test(arguments: ["2026-03-20T10:00:00Z", "2026-06-21T22:55:00Z", "2026-12-21T23:30:00Z"])
    func timelineAgreesWithTheProjection(_ text: String) throws {
        let (dir, _, project) = try desert()
        defer { try? FileManager.default.removeItem(at: dir) }
        let date = try Date(text, strategy: .iso8601)
        let timeline = try #require(WallpaperTimeline(project: project, coordinate: munich, around: date))

        for (a, b) in zip(timeline.slots, timeline.slots.dropFirst()) {
            #expect(a.end == b.start && a.entryID != b.entryID)
        }
        // Every 7 minutes over the 24 hours that start at `date`.
        for minutes in stride(from: 0, to: 24 * 60, by: 7) {
            let t = date.addingTimeInterval(Double(minutes) * 60)
            let result = try #require(Projector.project(project, on: .containing(t, at: munich)))
            #expect(timeline.slot(at: t)?.entryID == result.currentEntryID(at: t))
        }
        // The next change is known, also just before midnight.
        let slot = try #require(timeline.slot(at: date))
        #expect(slot.end > date && slot.end.timeIntervalSince(date) < 12 * 3_600)
        #expect(timeline.slot(at: slot.end)?.start == slot.end)
    }

    @Test func timelineForOneAndTwoImages() throws {
        var project = WallpaperProject(name: "Few")
        #expect(WallpaperTimeline(project: project, coordinate: munich, around: Date()) == nil)
        project.entries = [ImageEntry(source: .file(name: "a"), phase: .noon)]
        let one = try #require(WallpaperTimeline(project: project, coordinate: munich, around: Date()))
        #expect(one.slots.count == 1 && one.slot(at: Date()) != nil)
        project.entries.append(ImageEntry(source: .file(name: "b"), phase: .midnight))
        let two = try #require(WallpaperTimeline(project: project, coordinate: munich, around: Date()))
        #expect(two.slots.allSatisfy { $0.end.timeIntervalSince($0.start) < 13 * 3_600 })
        // No sun path at the pole.
        #expect(WallpaperTimeline(project: project, coordinate: Coordinate(latitude: 90, longitude: 0), around: Date()) == nil)
    }

    @Test func cyclingShowsEveryImage() throws {
        let (dir, _, project) = try desert()
        defer { try? FileManager.default.removeItem(at: dir) }
        let start = Date(timeIntervalSince1970: 1_800_000_010)
        let timeline = try #require(WallpaperTimeline(cycling: project, every: 120, around: start))
        let seen = (0 ..< 16).compactMap { timeline.slot(at: start.addingTimeInterval(Double($0) * 120))?.entryID }
        #expect(Set(seen).count == 16)
        #expect(timeline.slot(at: start).map { $0.end.timeIntervalSince($0.start) } == 120)
    }

    @Test func publishing() throws {
        let (dir, projects, project) = try desert()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PosterStore(root: dir.appendingPathComponent("group"))
        #expect(throws: (any Error).self) { try store.wallpaper(project.id) }

        let size = PixelSize(width: 66, height: 144)
        try store.publish(project, from: projects, size: size)
        let first = try store.wallpaper(project.id)
        #expect(first.project == project && first.size == size && first.files.count == 16)
        for entry in project.entries {
            let reader = try HEICReader(url: try #require(store.imageURL(of: entry.id, in: first)))
            #expect(reader.pixelSize(at: 0) == size)
        }
        // Publishing again leaves nothing of the old version behind.
        let smaller = try projects.removeEntry(project.entries[0].id, from: project.id)
        try store.publish(smaller, from: projects, size: size)
        let second = try store.wallpaper(project.id)
        #expect(second.files.count == 15)
        let folder = try #require(store.imageURL(of: smaller.entries[0].id, in: second)).deletingLastPathComponent()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 16)
    }

    @Test func settingsRoundTrip() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PosterStore(root: dir)
        #expect(throws: (any Error).self) { try store.loadSettings() }
        var settings = PosterSettings(coordinate: munich, defaultWallpaperID: UUID())
        settings.testInterval = 300
        try store.save(settings)
        #expect(try store.loadSettings() == settings)
    }

    @Test func logIsOnUnlessSwitchedOff() throws {
        let old = #"{"coordinate":{"latitude":48,"longitude":11},"defaultWallpaperID":"\#(UUID().uuidString)","showsDetails":false}"#
        var settings = try JSONDecoder().decode(PosterSettings.self, from: Data(old.utf8))
        #expect(settings.logs)
        settings.logs = false
        #expect(try JSONDecoder().decode(PosterSettings.self, from: JSONEncoder().encode(settings)).logs == false)
        settings.logs = true
        #expect(settings.logsStored == nil)
    }

    @Test func logAndReport() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PosterStore(root: dir)
        // Two processes at the same time.
        let a = PosterLog(store: store), b = PosterLog(store: store)
        #expect(a.isLocked == nil)
        try a.writeLockProbe()
        #expect(b.isLocked == false)

        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ kind: PosterEvent.Kind, _ offset: TimeInterval, _ change: (inout PosterEvent) -> Void) -> PosterEvent {
            var e = PosterEvent(kind, instance: "x", date: t.addingTimeInterval(offset))
            change(&e)
            return e
        }
        #expect(b.append(event(.screenOn, 30) { $0.shown = 3; $0.due = 4 }) == nil)
        a.append(event(.overdue, 10.5) { $0.shown = 2; $0.due = 3; $0.locked = true; $0.dimmed = true })
        a.append(event(.started, 0) { $0.due = 2; $0.memoryUsed = 20; $0.memoryLeft = 30 })
        a.append(event(.screenOn, 40) { $0.shown = 4; $0.due = 4 })
        a.append(event(.snapshot, 50) { $0.error = "no file"; $0.locked = true })

        let events = a.events()
        #expect(events.map(\.kind) == [.started, .overdue, .screenOn, .screenOn, .snapshot])
        let report = PosterReport(events)
        #expect(report.reads == 4 && report.failedReads == 1)
        #expect(report.readsWhileLocked == 1 && report.failedReadsWhileLocked == 1 && report.lastError == "no file")
        #expect(report.memoryLimit == 50 && report.largestMemory == 20)

        a.clear()
        #expect(a.events().isEmpty && b.isLocked == false)
    }
}

/// Who asks iOS for background time, and when nobody does.
@Suite struct PosterPresenceTests {
    let now = Date(timeIntervalSince1970: 1_798_500_000)
    private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    private func presence(seen: Double, mayAsk: Bool?, asked: Double? = nil, for date: Double? = nil) -> PosterPresence {
        var presence = PosterPresence(lastSeen: ago(seen))
        presence.mayAsk = mayAsk
        presence.askedAt = asked.map(ago)
        presence.askedFor = date.map(ago)
        return presence
    }

    @Test func appStopsWhenAnotherWallpaperIsSet() {
        #expect(AppRefresh.shouldAsk(presence(seen: 1, mayAsk: true), now: now))
        #expect(!AppRefresh.shouldAsk(presence(seen: 4, mayAsk: true), now: now))
        // Nobody could start it again.
        #expect(AppRefresh.shouldAsk(presence(seen: 4, mayAsk: false), now: now))
        #expect(AppRefresh.shouldAsk(presence(seen: 4, mayAsk: nil), now: now))
        #expect(AppRefresh.shouldAsk(nil, now: now))
    }

    @Test func switchingIsNoticedAtOnce() {
        var presence = PosterPresence(lastSeen: now)
        presence.mayAsk = true
        presence.seen("A", at: now)
        #expect(presence.isShown(at: now))
        presence.ended("A")
        #expect(!presence.isShown(at: now) && !AppRefresh.shouldAsk(presence, now: now))
        // Back again. The old instance may end after the new one has started.
        presence.seen("B", at: now)
        presence.ended("A")
        #expect(presence.isShown(at: now))
    }

    @Test func posterAsksOnlyWhenNoRequestIsWaiting() {
        let waiting = AppRefresh(ranAt: ago(2), askedFor: ago(-1)), stopped = AppRefresh(ranAt: ago(2))
        // Once, to find out whether it may.
        #expect(presence(seen: 0, mayAsk: nil).shouldAsk(app: waiting, now: now))
        #expect(!presence(seen: 0, mayAsk: true, asked: 5, for: 4).shouldAsk(app: waiting, now: now))
        // Back after a break: asks once, then waits for the app to run.
        #expect(presence(seen: 0, mayAsk: true, asked: 5, for: 4).shouldAsk(app: stopped, now: now))
        #expect(!presence(seen: 0, mayAsk: true, asked: 1, for: 1).shouldAsk(app: stopped, now: now))
        // Lost by iOS.
        #expect(presence(seen: 0, mayAsk: true, asked: 20, for: 19).shouldAsk(app: AppRefresh(ranAt: ago(18), askedFor: ago(17)), now: now))
        // Refused: tries again after a day.
        #expect(!presence(seen: 0, mayAsk: false, asked: 5).shouldAsk(app: stopped, now: now))
        #expect(presence(seen: 0, mayAsk: false, asked: 25).shouldAsk(app: stopped, now: now))
    }

    @Test func storesBothFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PosterStore(root: root)
        #expect(store.loadPresence() == nil && store.loadRefresh() == nil)
        let presence = presence(seen: 1, mayAsk: true, asked: 1, for: 0), refresh = AppRefresh(ranAt: now, askedFor: now)
        try store.save(presence)
        try store.save(refresh)
        #expect(store.loadPresence() == presence && store.loadRefresh() == refresh)
    }

    /// After a break the poster asks at once if the weather matters now, and otherwise for the usual time.
    @Test func asksAtOnceIfTheWeatherIsOutOfDate() throws {
        let berlin = Coordinate(latitude: 52.52, longitude: 13.4)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func next(_ time: String, last: String?) throws -> String {
            let now = try Date("2026-03-20T\(time):00Z", strategy: .iso8601)
            let last = try last.map { try Date("2026-03-20T\($0):00Z", strategy: .iso8601) }
            return WeatherSchedule.next(now: now, last: last, at: berlin, calendar: calendar).formatted(.iso8601).suffix(9).prefix(5).description
        }
        #expect(try next("16:00", last: "09:00") == "16:00")
        #expect(try next("16:00", last: nil) == "16:00")
        #expect(try next("16:00", last: "15:30") == "16:30")
        #expect(try next("11:00", last: "05:00") > "13:00")
    }
}
