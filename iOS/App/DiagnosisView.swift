import MacDynPaperKit
import SwiftUI

/// Answers from the poster's log to the questions only a real iPhone can answer.
struct DiagnosisView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let report = model.report
        List {
            Section {
                Toggle("Keep a log", isOn: Binding { model.settings?.logs ?? true } set: { value in model.changeTesting { $0.logs = value } })
            } footer: {
                if model.settings?.logs == false {
                    Text("Nothing new is written down. The entries so far stay until you clear the log.")
                } else if model.events.isEmpty {
                    Text("The wallpaper has not reported anything yet. Set it up first.")
                }
            }
            Section {
                count("Data read", report.reads, of: report.reads + report.failedReads)
                count("While locked", report.readsWhileLocked, of: report.readsWhileLocked + report.failedReadsWhileLocked)
                if let error = report.lastError {
                    VStack(alignment: .leading) {
                        Text("Last error")
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Access to the App’s Data")
            } footer: {
                Text("iOS may take up to a minute after locking before it counts as locked.")
            }
            Section("Still Images for iOS") {
                count("Saved", report.snapshotsSaved, of: report.snapshotsSaved + report.snapshotsFailed)
            }
            Section("Memory") {
                LabeledContent("Highest use", value: megabytes(report.largestMemory))
                LabeledContent("Limit set by iOS", value: megabytes(report.memoryLimit))
            }
            Section {
                NavigationLink("All Events", value: Route.events)
                ShareLink("Share Log", item: LogFile(events: model.events), preview: SharePreview("iDynPaper-Log.txt"))
                    .disabled(model.events.isEmpty)
                Button("Clear Log", role: .destructive) { model.clearLog() }
                    .disabled(model.events.isEmpty)
            }
        }
        .navigationTitle("Diagnosis")
        .refreshable { model.reloadLog() }
        .onAppear { model.reloadLog() }
    }

    private func count(_ title: LocalizedStringKey, _ good: Int, of all: Int) -> some View {
        LabeledContent(title) {
            Text(all == 0 ? "–" : "\(good) of \(all)")
                .foregroundStyle(all == 0 ? .secondary : good == all ? Color.green : .orange)
        }
    }

    private func megabytes(_ bytes: Int?) -> String {
        bytes.map { Int64($0).formatted(.byteCount(style: .memory)) } ?? "–"
    }
}

struct EventList: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        List(model.events, id: \.self) { event in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(event.kind.text)
                    Spacer()
                    Text(event.date, format: .dateTime.day().month().hour().minute().second())
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Text(event.summary).font(.caption).foregroundStyle(event.error == nil ? Color.secondary : .red)
            }
        }
        .navigationTitle("All Events")
        .refreshable { model.reloadLog() }
    }
}

private extension PosterEvent.Kind {
    var text: String {
        switch self {
        case .started: String(localized: "Started")
        case .snapshot: String(localized: "Still image for iOS")
        case .editor: String(localized: "Editor")
        case .screenOn: String(localized: "Screen on")
        case .screenOff: String(localized: "Screen off")
        case .overdue: String(localized: "Image became due")
        case .uncovered: String(localized: "Visible again")
        case .covered: String(localized: "App in front")
        case .ended: String(localized: "Ended")
        case .snapshotFailed: String(localized: "Still image failed")
        case .snapshotDone: String(localized: "Still image saved")
        case .prepared: String(localized: "Next image prepared")
        case .stillRequested: String(localized: "Still image requested")
        case .process: String(localized: "New process")
        case .chosen: String(localized: "Wallpaper chosen")
        case .weather: String(localized: "Weather loaded")
        }
    }
}

extension PosterEvent {
    /// Technical details, the same in all languages.
    var summary: String {
        func time(_ date: Date) -> String { date.formatted(.iso8601.time(includingFractionalSeconds: false)) }
        var parts = [instance]
        if let process { parts.append("pid \(process)") }
        if let due {
            parts.append(shown.map { $0 == due ? "#\(due)" : "#\($0) → #\(due)" } ?? "#\(due)")
        } else if let shown {
            parts.append("#\(shown)")
        }
        if let next { parts.append("next \(time(next))Z") }
        if locked == true { parts.append("locked") }
        if dimmed == true { parts.append("dimmed") }
        if let loadSeconds { parts.append(String(format: "load %.0f ms", loadSeconds * 1_000)) }
        if let memoryUsed { parts.append("\(memoryUsed / 1_048_576) MB") }
        if let memoryLeft { parts.append("\(memoryLeft / 1_048_576) MB left") }
        if let note, !note.isEmpty { parts.append(note) }
        if let error { parts.append(error) }
        return parts.joined(separator: " · ")
    }
}

/// The log as a text file, made only when it is shared.
private struct LogFile: Transferable {
    var events: [PosterEvent]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { file in
            Data(file.events.reversed().map { "\($0.date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) \($0.kind.rawValue) · \($0.summary)" }
                .joined(separator: "\n").utf8)
        }
        .suggestedFileName("iDynPaper-Log.txt")
    }
}
