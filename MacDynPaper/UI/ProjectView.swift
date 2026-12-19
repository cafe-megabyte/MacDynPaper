import MacDynPaperKit
import SwiftUI
import UniformTypeIdentifiers

struct ProjectView: View {
    @Environment(AppModel.self) private var model
    let projectID: UUID
    @FocusState private var isListFocused: Bool

    private var previewDay: Int? {
        get { model.previewDay }
        nonmutating set { model.previewDay = newValue }
    }

    var body: some View {
        if let project = model.project(projectID) {
            content(project)
                .navigationTitle(Text(project.name))
                .toolbar {
                    ToolbarItem {
                        Button {
                            model.addImagesWithPanel(to: projectID)
                        } label: {
                            Label("Add Images", systemImage: "photo.badge.plus")
                        }
                    }
                }
                // Single images only; a lone dynamic wallpaper may be taken apart (PLAN §12).
                .fileDrop { model.handleDrop($0, on: .project(projectID)) }
        }
    }

    @ViewBuilder
    private func content(_ project: WallpaperProject) -> some View {
        VStack(spacing: 0) {
            header(project)
            Divider()
            if !project.entries.isEmpty, model.today != nil {
                yearBar(showsOriginal: project.entries.contains { $0.original != nil })
                if let previewDay { previewBanner(previewDay) }
            }
            Divider()
            if project.entries.isEmpty {
                ContentUnavailableView {
                    Label("No Images", systemImage: "photo.on.rectangle")
                } description: {
                    Text("Add at least two images, or drop them here.")
                } actions: {
                    Button("Add Images…") { model.addImagesWithPanel(to: projectID) }
                }
            } else {
                // Re-evaluated every 30 s so the "now" marker follows the sun.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let day = model.solarDay(containing: previewDay.map(model.date(ofDay:)) ?? context.date)
                    // Today with the weather's shift (PLAN §17), other days by the sun alone.
                    let projection = day.flatMap { Projector.project(project, on: $0, model: model.macOSSunModel ?? .timeZoneMeridian,
                                                                     dimming: previewDay == nil ? model.dimming : nil) }
                    let showsOriginal = project.entries.contains { $0.original != nil }
                    let originals = showsOriginal ? projection.map { OriginalTiming.moments(for: project.entries, on: $0.day, model: model.macOSSunModel ?? .timeZoneMeridian) } ?? [:] : [:]
                    let currentID = previewDay == nil ? projection?.currentEntryID(at: context.date) : nil
                    let isActive = project.id == model.settings.activeProjectID
                    @Bindable var model = model
                    List(selection: $model.selectedImageID) {
                        ForEach(project.sortedEntries) { entry in
                            ImageRow(project: project, entry: entry, item: projection?.item(for: entry.id),
                                     day: projection?.day, isToday: previewDay == nil, showsOriginal: showsOriginal,
                                     originalMoment: originals[entry.id],
                                     now: currentID == entry.id ? (isActive ? .shown : .wouldBeShown) : nil) {
                                model.selectedImageID = entry.id
                                model.isPreviewOpen = true
                                // So that the arrow keys move through the images.
                                isListFocused = true
                            }
                        }
                    }
                    .focused($isListFocused)
                    // Like Quick Look in the Finder.
                    .onKeyPress(.space) {
                        guard !model.isEditingTime, model.isPreviewOpen || model.selectedImageID != nil else { return .ignored }
                        model.isPreviewOpen.toggle()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        guard !model.isEditingTime, model.isPreviewOpen else { return .ignored }
                        model.isPreviewOpen = false
                        return .handled
                    }
                    // Tinted while previewing another day: the list no longer shows the desktop.
                    .scrollContentBackground(previewDay == nil ? .automatic : .hidden)
                    .background(previewDay == nil ? Color.clear : Color.accentColor.opacity(0.06))
                }
            }
        }
    }

    // MARK: - Year preview

    private var calendar: Calendar { .current }

    private var daysInYear: Int {
        calendar.range(of: .day, in: .year, for: model.now)?.count ?? 365
    }

    private var todayOfYear: Int {
        calendar.ordinality(of: .day, in: .year, for: model.now) ?? 1
    }

    private func dayText(_ day: Int) -> String {
        model.date(ofDay: day).formatted(.dateTime.day().month(.abbreviated))
    }

    private func yearBar(showsOriginal: Bool) -> some View {
        let shown = previewDay ?? todayOfYear
        let binding = Binding<Double>(
            get: { Double(shown) },
            set: { value in
                let day = Int(value.rounded())
                previewDay = day == todayOfYear ? nil : day
            })
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Label("Preview", systemImage: "eye")
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help(Text("Shows the times on another day of the year. Changes only this list, not the desktop."))
                Text(verbatim: dayText(1)).font(.caption).foregroundStyle(.secondary)
                Slider(value: binding, in: 1 ... Double(daysInYear))
                    .accessibilityLabel(Text("Through the year"))
                    .accessibilityValue(Text(verbatim: dayText(shown)))
                Text(verbatim: dayText(daysInYear)).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: dayText(shown))
                    .monospacedDigit()
                    .frame(width: 64, alignment: .trailing)
            }
            if showsOriginal {
                Text("Gray: when the original file shows the image.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// Shown while the list previews another day than today.
    private func previewBanner(_ day: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "eye")
            Text("Preview of \(dayText(day)). The desktop still shows today.")
            Spacer()
            Button("Back to Today") { previewDay = nil }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12))
    }

    /// Which sun macOS computes (PLAN §13 R6). Global, but in the header with the other
    /// controls that act on the desktop, so its effect is visible at once.
    private var sunSwitch: some View {
        HStack(spacing: 8) {
            Label("Sun position in macOS", systemImage: "desktopcomputer")
                .lineLimit(1)
                .fixedSize()
            Picker("Sun position in macOS", selection: Binding(get: { model.settings.macOSSun },
                                                                 set: { model.setMacOSSun($0) })) {
                Text("Automatic").tag(MacOSSun.Setting.automatic)
                Text("With location").tag(MacOSSun.Setting.withLocation)
                Text("Without location").tag(MacOSSun.Setting.withoutLocation)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if model.settings.macOSSun == .automatic {
                Text(usesLocation ? "currently with location" : "currently without location")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
        .help(Text("macOS computes the sun at this Mac's location if it knows it, otherwise without the location. With a dynamic wallpaper, System Settings › Wallpaper then says “based on your location”. If the images change at the wrong times, try the other setting. Applies to all wallpapers."))
    }

    private var usesLocation: Bool {
        if case .location = model.macOSSunModel { true } else { false }
    }

    private func header(_ project: WallpaperProject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow(project)
            if !project.entries.isEmpty {
                sunSwitch
                WeatherSwitch()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func headerRow(_ project: WallpaperProject) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(project.entries.count) images")
                    .font(.headline)
                if let size = project.pixelSize {
                    Text(verbatim: size.description).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let progress = model.buildProgress[project.id] {
                ProgressView(value: progress) {
                    Text("Building wallpaper…")
                }
                .frame(width: 180)
            }
            if project.id == model.settings.activeProjectID {
                Label("Active", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
            } else {
                Button("Set Active") { model.setActive(project.id) }
                    .disabled(!project.isActivatable)
                    .help(project.isActivatable ? Text(verbatim: "") : Text("A dynamic wallpaper needs at least two images."))
            }
        }
    }
}
