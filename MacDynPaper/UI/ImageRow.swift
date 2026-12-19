import MacDynPaperKit
import SwiftUI

struct ImageRow: View {
    /// The image macOS shows right now (PLAN §13 R1).
    enum NowState {
        /// In the active wallpaper: on the desktop right now.
        case shown
        /// In another wallpaper: would be on the desktop if it were active.
        case wouldBeShown
    }

    @Environment(AppModel.self) private var model
    let project: WallpaperProject
    let entry: ImageEntry
    let item: Projector.Item?
    let day: SolarDay?
    /// `false` while the year preview shows another day.
    let isToday: Bool
    /// Reserve the column for the original time (the project has imported images).
    let showsOriginal: Bool
    /// When the original file shows this image on `day` (`nil`: not at all, or no original).
    let originalMoment: OriginalTiming.Moment?
    /// Set for the image that is (or would be) on the desktop right now.
    let now: NowState?
    /// Shows this image in the floating preview.
    let onPreview: () -> Void

    /// The time by the sun alone, without the weather's shift.
    private var clearTime: Date? { item.map { $0.time.addingTimeInterval(-$0.weatherShift) } }

    @State private var isOverThumbnail = false
    @State private var thumbnail: NSImage?
    @State private var editingTime = false
    @State private var pickedTime = Date()

    var body: some View {
        HStack(spacing: 12) {
            previewButton
            if showsOriginal { originalTime }
            timeButton
            if let day, let item {
                SunGlyph(day: day, time: item.time, altitude: item.position.altitude, band: entry.phase.band)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.phase.bandText)
                Text(entry.phase.halfText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let now { nowBadge(now) }
            if project.effectiveLightEntry?.id == entry.id { badge(Text("Light"), systemImage: "sun.max") }
            if project.effectiveDarkEntry?.id == entry.id { badge(Text("Dark"), systemImage: "moon") }
        }
        .padding(.vertical, 4)
        .listRowBackground(
            now.map { _ in
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.14))
                    .padding(.horizontal, 4)
            })
        // Separators start at the thumbnail, not at whichever text happens to come first.
        .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
        .contextMenu {
            Button("Replace Image…") { model.replaceImageWithPanel(entry.id, in: project.id) }
            Button("Use for Light Mode") { model.setLight(entry.id, in: project.id) }
            Button("Use for Dark Mode") { model.setDark(entry.id, in: project.id) }
            Divider()
            Button("Reset to Default") { model.reset(entry.id, in: project.id) }
                .disabled(!model.canReset(entry.id, in: project))
            Divider()
            Button("Delete", role: .destructive) { model.removeEntry(entry.id, from: project.id) }
        }
        .task(id: entry.id.uuidString + "\(entry.source)") {
            if let url = await model.thumbnailURL(for: entry, in: project.id) {
                thumbnail = NSImage(contentsOf: url)
            }
        }
    }

    private var previewButton: some View {
        Button(action: onPreview) {
            thumbnailView
                .overlay {
                    if isOverThumbnail {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(Circle().fill(.black.opacity(0.55)))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOverThumbnail = $0 }
        .help(Text("Show large (Space)"))
        .accessibilityLabel(Text("Show large"))
    }

    private var thumbnailView: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay {
            if now != nil {
                RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor, lineWidth: 2.5)
            }
        }
    }

    /// The original file's time for this image on the shown day, grayed (PLAN §12).
    private var originalTime: some View {
        HStack(spacing: 6) {
            if let day, let original = entry.original, item != nil {
                Group {
                    if let moment = originalMoment {
                        let reached = moment.miss <= OriginalTiming.reachedWithin
                        HStack(spacing: 2) {
                            Text(verbatim: (reached ? "" : "≈") + moment.time.roundedToMinute.formatted(date: .omitted, time: .shortened))
                                .monospacedDigit()
                            offsetMarker(day.dayOffset(of: moment.time.roundedToMinute), day: day)
                        }
                        .help(originalHelp(original, miss: moment.miss))
                    } else {
                        Text(verbatim: "—")
                            .help(Text("Original: the original file does not show this image on this day."))
                    }
                }
                .foregroundStyle(.tertiary)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(width: 100, alignment: .trailing)
    }

    private func originalHelp(_ original: OriginalTiming, miss: Double) -> Text {
        switch original {
        case .clock:
            Text("Original: the fixed clock time stored in the imported file.")
        case .sun where miss <= OriginalTiming.reachedWithin:
            Text("Original: when macOS shows this image from the original file and its sun reaches the stored altitude.")
        case .sun:
            Text("Original: macOS shows this image from the original file, but on this day its sun stays at least \(Int(miss.rounded()))° away from the stored altitude. Shown is the closest moment.")
        }
    }

    @ViewBuilder
    private func offsetMarker(_ offset: Int, day: SolarDay) -> some View {
        if offset != 0 {
            Text(verbatim: offset > 0 ? "+1" : "−1")
                .font(.caption2).foregroundStyle(.secondary)
                .help(offset > 0 ? Text("Next day") : Text("Previous day"))
        }
    }

    // "today at HH:mm", editable (PLAN §6.4). Shows the time by the sun; the weather's shift
    // (PLAN §17) goes below it.
    private var timeButton: some View {
        Button {
            pickedTime = clearTime?.roundedToMinute ?? Date()
            editingTime = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 3) {
                    Text(clearTime.map { $0.roundedToMinute.formatted(date: .omitted, time: .shortened) } ?? "—")
                        .monospacedDigit()
                        .font(.title3)
                    if let day, let clearTime {
                        offsetMarker(day.dayOffset(of: clearTime.roundedToMinute), day: day)
                    }
                }
                if let item, abs(item.weatherShift) >= 60 {
                    Label {
                        Text(verbatim: item.time.roundedToMinute.formatted(date: .omitted, time: .shortened))
                            .monospacedDigit()
                    } icon: {
                        Image(systemName: "cloud")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(Text("Because of the weather, today at this time."))
                }
            }
            .frame(width: 84, alignment: .leading)
        }
        .buttonStyle(.plain)
        .disabled(item == nil)
        .help(isToday ? Text("Today at this time. Click to change.")
                      : Text("At this time on the selected day. Click to change."))
        .popover(isPresented: $editingTime) {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    if isToday {
                        Text("Show this image today at")
                    } else {
                        Text("Show this image on \(dayText) at")
                    }
                }
                .font(.headline)
                DatePicker("Time", selection: $pickedTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.field)
                Text("The time then moves with the seasons.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { editingTime = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Set") {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: pickedTime)
                        editingTime = false
                        model.setTime(hour: c.hour ?? 0, minute: c.minute ?? 0, for: entry.id, in: project.id, on: day)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
            .frame(width: 240)
            .onAppear { model.isEditingTime = true }
            .onDisappear { model.isEditingTime = false }
        }
    }

    private var dayText: String {
        (day?.noon ?? Date()).formatted(.dateTime.day().month(.wide))
    }

    private func nowBadge(_ state: NowState) -> some View {
        Label("Now", systemImage: "circle.fill")
            .labelStyle(NowLabelStyle())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.accentColor))
            .help(state == .shown ? Text("On the desktop right now.")
                                  : Text("Would be on the desktop right now if this wallpaper were active."))
    }

    private struct NowLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.icon.font(.system(size: 6))
                configuration.title
            }
        }
    }

    private func badge(_ text: Text, systemImage: String) -> some View {
        Label { text } icon: { Image(systemName: systemImage) }
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(.quaternary))
    }
}
