import MacDynPaperKit
import SwiftUI

/// The list of wallpapers.
struct MainView: View {
    @Environment(PhoneModel.self) private var model
    @State private var deleting: WallpaperProject?

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            Group {
                if let failure = model.failure {
                    ContentUnavailableView("Something went wrong", systemImage: "exclamationmark.triangle", description: Text(failure))
                } else {
                    list
                }
            }
            .navigationTitle("iDynPaper")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .wallpaper(let id): WallpaperScreen(id: id)
                case .location: LocationScreen()
                case .weather: WeatherScreen()
                case .diagnosis: DiagnosisView()
                case .events: EventList()
                }
            }
        }
        .safeAreaInset(edge: .bottom) { ProgressBar() }
        .alert(model.notice?.title ?? "", isPresented: Binding { model.notice != nil } set: { if !$0 { model.notice = nil } }) {
        } message: {
            Text(model.notice?.message ?? "")
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(model.wallpapers) { project in
                    NavigationLink(value: Route.wallpaper(project.id)) { WallpaperRow(project: project) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash") { deleting = project }.tint(.red)
                        }
                }
                if model.isReady, model.wallpapers.isEmpty {
                    ContentUnavailableView("No Wallpapers", systemImage: "photo.on.rectangle",
                                           description: Text("Import a dynamic wallpaper, or make one from your photos."))
                }
            } footer: {
                if !model.wallpapers.isEmpty {
                    Text("To set one up, touch and hold the lock screen, tap + and scroll to iDynPaper. Swipe sideways there to choose the wallpaper.")
                }
            }
            Section {
                Toggle("Show details on the wallpaper", isOn: details)
                Picker("Change the image", selection: interval) {
                    Text("With the sun").tag(TimeInterval?.none)
                    ForEach([2, 5, 15], id: \.self) { minutes in
                        Text("Every \(minutes) minutes").tag(TimeInterval?.some(Double(minutes) * 60))
                    }
                }
                NavigationLink("Diagnosis", value: Route.diagnosis)
            } header: {
                Text("Testing")
            } footer: {
                Text("The wallpaper notices changes the next time the screen goes on or you leave an app.")
            }
        }
        .toolbar { AddMenu("Import", systemImage: "plus", kinds: .wallpapers) { await model.add($0) } }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                            titleVisibility: .visible, presenting: deleting) { project in
            Button("Delete", role: .destructive) { Task { await model.delete(project.id) } }
        } message: { _ in
            Text("Its images are deleted from this app. Lock screens with it show another wallpaper.")
        }
    }

    private var details: Binding<Bool> {
        Binding { model.settings?.showsDetails ?? false } set: { value in model.changeTesting { $0.showsDetails = value } }
    }

    private var interval: Binding<TimeInterval?> {
        Binding { model.settings?.testInterval } set: { value in model.changeTesting { $0.testInterval = value } }
    }
}

private struct WallpaperRow: View {
    @Environment(PhoneModel.self) private var model
    let project: WallpaperProject

    var body: some View {
        TimelineView(.everyMinute) { context in
            let current = model.current(project, at: context.date)
            HStack(spacing: 14) {
                PhoneImage(file: current?.file, height: 110)
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name).font(.headline)
                    Group {
                        Text("\(project.entries.count) images")
                        if let current {
                            Text("Next at \(current.until, format: .dateTime.hour().minute())")
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// An image as the lock screen shows it.
struct PhoneImage: View {
    @Environment(PhoneModel.self) private var model
    var file: URL?
    var height: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: height * model.screen.width / model.screen.height, height: height)
        .clipShape(.rect(cornerRadius: height * 0.08))
        .accessibilityHidden(true)
        .task(id: file) {
            guard let file else { return }
            let pixels = Int(height * 3)
            image = await ImageLoader.run { (try? HEICReader(url: file))?.image(at: 0, maxPixelSize: pixels) }.map { UIImage(cgImage: $0) }
        }
    }
}

/// Decodes images for the screen one after the other, on a thread of its own. Decoding HEIC blocks its
/// thread until VideoToolbox answers; a list of images doing that at once took all threads of Swift's
/// pool, and none of them ever finished.
enum ImageLoader {
    private static let queue = DispatchQueue(label: "images", qos: .userInitiated)

    static func run(_ decode: @escaping @Sendable () -> CGImage?) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: decode()) }
        }
    }
}

/// Shown while images are prepared for the poster.
struct ProgressBar: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        if let progress = model.progress, progress.count > 0 {
            ProgressView(value: Double(progress.done), total: Double(progress.count)) { Text("Preparing the images…") }
                .padding()
                .background(.regularMaterial, in: .rect(cornerRadius: 20))
                .padding(.horizontal)
        }
    }
}
