import MacDynPaperKit
import SwiftUI

/// One wallpaper: what it shows now, and its images through the day.
struct WallpaperScreen: View {
    @Environment(PhoneModel.self) private var model
    let id: UUID

    @State private var editing: ImageEntry?
    @State private var showsCrop = false
    @State private var isRenaming = false
    @State private var name = ""
    @State private var isDeleting = false
    @State private var exported: ExportedFile?

    var body: some View {
        if let project = model.wallpaper(id) {
            TimelineView(.everyMinute) { context in
                list(project, at: context.date)
            }
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AddMenu("Add Images", systemImage: "photo.badge.plus", kinds: .images) { await model.addImages($0, to: id) }
                Menu("More", systemImage: "ellipsis") {
                    Button("Share as .dynpaper", systemImage: "square.and.arrow.up") {
                        Task { exported = await model.export(id).map(ExportedFile.init) }
                    }
                    Button("Rename", systemImage: "pencil") {
                        name = project.name
                        isRenaming = true
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
                }
                .disabled(model.isWorking)
            }
            .sheet(item: $editing) { TimeEditor(project: project, entry: $0) }
            .fullScreenCover(isPresented: $showsCrop) { CropView(project: project) }
            .sheet(item: $exported) { file in ShareSheet(url: file.url) }
            .alert("Rename Wallpaper", isPresented: $isRenaming) {
                TextField("Name", text: $name)
                Button("Rename") { Task { await model.rename(id, to: name) } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete “\(project.name)”?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await model.delete(id) } }
            } message: {
                Text("Its images are deleted from this app. Lock screens with it show another wallpaper.")
            }
        }
    }

    private func list(_ project: WallpaperProject, at now: Date) -> some View {
        let current = model.current(project, at: now)
        let day = model.today(at: now)
        let projection = Projector.project(project, on: day, dimming: model.dimming)
        return List {
            Section {
                HStack(spacing: 20) {
                    PhoneImage(file: current?.file, height: 230)
                    VStack(alignment: .leading, spacing: 12) {
                        if let current {
                            Text("Image \(current.number) of \(current.count), until \(current.until, format: .dateTime.hour().minute())")
                                .foregroundStyle(.secondary)
                        }
                        Button("Choose Crop", systemImage: "crop") { showsCrop = true }
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Next to the times they move; they apply to all wallpapers.
            Section {
                NavigationLink(value: Route.location) {
                    LabeledContent { LocationText() } label: { Label("Location", systemImage: "location") }
                }
                NavigationLink(value: Route.weather) {
                    LabeledContent { WeatherSummary(day: day) } label: { Label("Weather", systemImage: "cloud.sun") }
                }
            } footer: {
                Text("Applies to all wallpapers.")
            }
            Section {
                ForEach(project.sortedEntries) { entry in
                    Button { editing = entry } label: {
                        ImageRow(file: model.file(of: entry.id, in: id), entry: entry, item: projection?.item(for: entry.id), day: day,
                                 isNow: current?.entryID == entry.id)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(allowsFullSwipe: false) {
                        // A wallpaper without images would show nothing.
                        if project.entries.count > 1 {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await model.removeImage(entry.id, from: id) }
                            }
                        }
                    }
                }
            } header: {
                Text("Images Today")
            } footer: {
                Text("Tap an image to change its time. The time then moves with the seasons.")
            }
        }
    }
}

private struct ImageRow: View {
    var file: URL?
    let entry: ImageEntry
    let item: Projector.Item?
    let day: SolarDay
    let isNow: Bool

    var body: some View {
        HStack(spacing: 14) {
            PhoneImage(file: file, height: 72)
            VStack(alignment: .leading, spacing: 1) {
                if let item {
                    let clear = item.time.addingTimeInterval(-item.weatherShift)
                    Text(clear.roundedToMinute, format: .dateTime.hour().minute()).font(.title3.monospacedDigit())
                    if abs(item.weatherShift) >= 60 {
                        HStack(spacing: 4) {
                            Image(systemName: "cloud")
                            Text(item.time.roundedToMinute, format: .dateTime.hour().minute())
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Because of the weather, today at this time.")
                    }
                } else {
                    Text(verbatim: "—").font(.title3)
                }
                Text(entry.phase.bandText).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if isNow {
                Text("Now")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Color.accentColor, in: .capsule)
            }
            if let item { SunGlyph(day: day, time: item.time, altitude: item.position.altitude, band: entry.phase.band) }
        }
        .contentShape(.rect)
    }
}

/// Sets when an image appears.
private struct TimeEditor: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: WallpaperProject
    let entry: ImageEntry
    @State private var time = Date()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                PhoneImage(file: model.file(of: entry.id, in: project.id), height: 260)
                Text("Show Today At").font(.headline)
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                Text(problem ?? String(localized: "The time then moves with the seasons."))
                    .font(.footnote)
                    .foregroundStyle(problem == nil ? Color.secondary : .red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Spacer(minLength: 0)
            }
            .padding(.top)
            .navigationTitle("Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Set", action: set).disabled(model.isWorking) }
            }
        }
        .onAppear { time = model.today(at: Date()).time(for: entry.phase)?.roundedToMinute ?? Date() }
        .onChange(of: time) { problem = nil }
    }

    private func set() {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        Task {
            problem = await model.setTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0, of: entry.id, in: project)
            if problem == nil { dismiss() }
        }
    }
}

// MARK: - Sharing

private struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// AirDrop to the Mac, Save to Files and so on. Removes the file afterwards.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(folder: url.deletingLastPathComponent()) }

    final class Coordinator {
        let folder: URL
        init(folder: URL) { self.folder = folder }
        deinit { try? FileManager.default.removeItem(at: folder) }
    }
}
