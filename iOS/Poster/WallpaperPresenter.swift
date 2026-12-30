import MacDynPaperKit
import os
import UIKit

private let logger = Logger(subsystem: "de.cafe-megabyte.MacDynPaper.iOS", category: "poster")

/// Finds out which image is due and shows it. One per view, as several instances of the poster run at
/// the same time. Reads the data of the app anew at every event, because the app cannot reach a
/// suspended poster; that is two small files, and the image only if it changed.
final class WallpaperPresenter {
    private static let log = PosterStore.shared().map(PosterLog.init)
    /// Switched off in the app. Read anew with the settings; without them, the log says why.
    private static var isLogging = (try? PosterStore.shared()?.loadSettings())?.logs ?? true
    /// An image due this soon counts as due, or it would change right after somebody looks.
    private static let tolerance: TimeInterval = 5
    /// How far ahead the next image gets ready. Nobody looks at the wallpaper for longer.
    private static let foresight: TimeInterval = 5 * 60

    private let view: WallpaperView
    /// Chosen in the editor; `nil` means the default one.
    var wallpaperID: UUID?
    /// Resolution of the image, 1 for all of it.
    private let scale: Double
    let instance = String(UUID().uuidString.prefix(4))
    private var shownFile: URL?
    private(set) var shownNumber: Int?
    /// From when on any sign of life from iOS is a reason to look again: when the next image is due.
    /// After an error that is soon: right after a restart, the data may only become readable with the first unlock.
    private(set) var nextAttempt: Date?
    /// Lies on the view already and fades in when it is due.
    private var next: Content?

    init(view: WallpaperView, wallpaper: UUID?, scale: Double = 1) {
        self.view = view
        self.scale = scale
        wallpaperID = wallpaper
    }

    private struct Content {
        var file: URL
        var size: PixelSize
        var number: Int
        var count: Int
        var slot: WallpaperTimeline.Slot
        var showsDetails: Bool
        /// For the log.
        var source: String
    }

    private struct Failure: Error, CustomStringConvertible { var description: String }

    private func content(at date: Date) throws -> Content {
        guard let store = PosterStore.shared() else { throw Failure(description: "no access to the App Group") }
        let settings = try store.loadSettings()
        Self.isLogging = settings.logs
        let wallpaper = try store.wallpaper(chosen: wallpaperID, settings)
        let weather = settings.weather.source == .off ? nil : store.loadWeather()
        let dimming = weather?.dimming(for: settings, now: date)
        guard let slot = settings.timeline(of: wallpaper.project, around: date, dimming: dimming)?.slot(at: date) else {
            throw Failure(description: "no image is due (sun path not usable here?)")
        }
        let entries = wallpaper.project.sortedEntries
        guard let file = store.imageURL(of: slot.entryID, in: wallpaper),
              let index = entries.firstIndex(where: { $0.id == slot.entryID }) else {
            throw Failure(description: "the due image was not prepared")
        }
        var source = "wallpaper \(wallpaper.project.id.uuidString.prefix(4))" + (wallpaperID == nil ? " (default)" : "")
        if let weather {
            let age = Int(date.timeIntervalSince(weather.report.fetched) / 60)
            source += dimming == nil ? ", weather not usable, \(age) min old" : ", weather \(age) min old"
        }
        return Content(file: file, size: wallpaper.size, number: index + 1, count: entries.count, slot: slot, showsDetails: settings.showsDetails, source: source)
    }

    /// Shows the due image. `fading` only if somebody sees the change. Returns whether the image changed.
    @discardableResult
    func refresh(_ kind: PosterEvent.Kind, dimmed: Bool, fading: Bool = false, note: String? = nil) -> Bool {
        let before = shownFile
        var event = PosterEvent(kind, instance: instance)
        event.note = note
        event.shown = shownNumber
        event.dimmed = dimmed
        do {
            let content = try content(at: event.date.addingTimeInterval(Self.tolerance))
            event.due = content.number
            event.note = [content.source, note].compactMap { $0 }.joined(separator: ", ")
            event.next = content.slot.end
            nextAttempt = content.slot.end
            if content.file != shownFile {
                if let next, next.file == content.file, next.slot.start <= event.date {
                    view.turnToNext()
                } else {
                    let began = CACurrentMediaTime()
                    let image = try image(of: content)
                    event.loadSeconds = CACurrentMediaTime() - began
                    view.show(image, details: nil, fading: fading && shownFile != nil && WallpaperView.mayFade)
                }
                shownFile = content.file
                shownNumber = content.number
            }
            view.show(details: content.showsDetails ? details(of: content, event) : nil)
            discardNext()
        } catch {
            let message = Self.describe(error)
            event.error = message
            nextAttempt = event.date.addingTimeInterval(2)
            // Better an old image than none. Without any, the wallpaper itself says what is wrong.
            if shownFile == nil { view.show(nil, details: "iDynPaper\n\(message)", fading: false) }
        }
        Self.record(event)
        return shownFile != before
    }

    /// Decoded here and now: the image must be complete before iOS shows or photographs the view.
    private func image(of content: Content) throws -> CGImage {
        let reader = try HEICReader(url: content.file)
        let pixels = Int(Double(max(content.size.width, content.size.height)) * scale)
        return try scale < 1 ? reader.image(at: 0, maxPixelSize: pixels) ?? reader.image(at: 0) : reader.image(at: 0)
    }

    /// Gets the next image ready, if it is due soon. It then appears on time, though iOS suspends the
    /// poster long before.
    func prepareNext() {
        guard next == nil, shownFile != nil, let date = nextAttempt, date.timeIntervalSinceNow < Self.foresight,
              let content = try? content(at: date.addingTimeInterval(0.5)), content.file != shownFile,
              let image = try? image(of: content) else { return }
        let event = PosterEvent(.prepared, instance: instance)
        view.prepare(image, details: content.showsDetails ? details(of: content, event) : nil,
                     in: max(0, content.slot.start.timeIntervalSinceNow), fading: WallpaperView.mayFade)
        next = content
        note(.prepared, note: "#\(content.number) at \(content.slot.start.formatted(.iso8601.time(includingFractionalSeconds: false)))")
    }

    /// Nobody sees the wallpaper any more. If the next image has appeared by now, it stays.
    func finish() {
        if let next, next.slot.start <= Date() {
            view.turnToNext()
            shownFile = next.file
            shownNumber = next.number
        }
        discardNext()
        view.finishFade()
    }

    private func discardNext() {
        next = nil
        view.discardNext()
    }

    private static func describe(_ error: any Error) -> String {
        if let failure = error as? Failure { return failure.description }
        let error = error as NSError
        let cause = (error.userInfo[NSUnderlyingErrorKey] as? NSError).map { " (\($0.domain) \($0.code))" } ?? ""
        return "\(error.localizedDescription) \(error.domain) \(error.code)\(cause)"
    }

    /// Notes something that changes nothing on the wallpaper.
    func note(_ kind: PosterEvent.Kind, dimmed: Bool? = nil, note: String? = nil, error: String? = nil) {
        var event = PosterEvent(kind, instance: instance)
        event.dimmed = dimmed
        event.shown = shownNumber
        event.note = note
        event.error = error
        Self.record(event)
    }

    /// Notes once per process what may differ between a real iPhone and the simulator.
    static func noteProcess(_ note: String) {
        guard isLogging, let log else { return }
        let note = Processes.begin(in: log.directory) + " · " + note
        var event = PosterEvent(.process, instance: "-")
        event.note = "\(ProcessInfo.processInfo.operatingSystemVersionString) · \(note)"
        record(event)
    }

    private static func record(_ event: PosterEvent) {
        guard isLogging else { return }
        var event = event
        event.process = getpid()
        event.locked = log?.isLocked
        event.memoryUsed = memoryFootprint()
        let left = os_proc_available_memory()
        event.memoryLeft = left > 0 ? left : nil
        let failure = log?.append(event)
        logger.notice("""
        \(event.instance, privacy: .public) \(event.kind.rawValue, privacy: .public) shown \(event.shown ?? 0) due \(event.due ?? 0) \
        next \(event.next?.description ?? "-", privacy: .public) \(event.note ?? "", privacy: .public) \(event.error ?? "", privacy: .public) \
        \(failure.map { "log: \($0)" } ?? "", privacy: .public)
        """)
    }

    private func details(of content: Content, _ event: PosterEvent) -> String {
        func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().second()) }
        return """
        \(content.number)/\(content.count)
        \(time(content.slot.start)) – \(time(content.slot.end))
        \(event.kind.rawValue) \(time(event.date)) \(instance)
        """
    }

    /// The number iOS measures the memory limit against.
    private static func memoryFootprint() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : nil
    }
}
