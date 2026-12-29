import CoreTransferable
import MacDynPaperKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A button that brings in files, from the Files app or from the photos.
struct AddMenu: View {
    enum Kinds {
        /// Finished wallpapers, or images for a new one.
        case wallpapers
        /// Images for an existing wallpaper.
        case images
    }

    let title: LocalizedStringKey
    let systemImage: String
    let kinds: Kinds
    let add: ([URL]) async -> Void

    @Environment(PhoneModel.self) private var model
    @State private var showsFiles = false
    @State private var showsPhotos = false
    @State private var photos: [PhotosPickerItem] = []

    init(_ title: LocalizedStringKey, systemImage: String, kinds: Kinds, add: @escaping ([URL]) async -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.kinds = kinds
        self.add = add
    }

    private var types: [UTType] {
        kinds == .images ? [.image] : [UTType(exportedAs: ProjectBundle.typeIdentifier, conformingTo: .package), .image]
    }

    var body: some View {
        Menu(title, systemImage: systemImage) {
            Button("From Files", systemImage: "folder") { showsFiles = true }
            Button("From Photos", systemImage: "photo.on.rectangle") { showsPhotos = true }
        }
        .disabled(model.isWorking || !model.isReady)
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: types, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await add(urls) }
            case .failure(let error): model.notice = .init(title: String(localized: "Something went wrong"), message: error.localizedDescription)
            }
        }
        // `.current`: the original file. A converted dynamic wallpaper would lose all but one image.
        .photosPicker(isPresented: $showsPhotos, selection: $photos, matching: .images, preferredItemEncoding: .current)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { await add(photos: items) }
        }
    }

    private func add(photos items: [PhotosPickerItem]) async {
        var files: [PhotoFile] = []
        do {
            for item in items {
                if let file = try await item.loadTransferable(type: PhotoFile.self) { files.append(file) }
            }
            await add(files.map(\.url))
        } catch {
            model.notice = .init(title: String(localized: "Something went wrong"), message: error.localizedDescription)
        }
        for file in files { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
    }
}

/// The unchanged file of a photo, as a temporary copy.
private struct PhotoFile: Transferable {
    var url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Photos/\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PhotoFile(url: copy)
        }
    }
}
