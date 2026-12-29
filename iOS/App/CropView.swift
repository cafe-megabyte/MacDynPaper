import MacDynPaperKit
import SwiftUI

/// Chooses the part of the images that the iPhone shows: drag to move, pinch to zoom.
struct CropView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: WallpaperProject

    @State private var crop: ImageCrop
    @State private var image: UIImage?
    @State private var lastTranslation = CGSize.zero
    @State private var lastMagnification = 1.0

    init(project: WallpaperProject) {
        self.project = project
        _crop = State(initialValue: project.phoneCrop ?? .centered)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { geometry in
                    let frame = fitted(in: geometry.size)
                    preview(frame)
                        .frame(width: frame.width, height: frame.height)
                        .clipShape(.rect(cornerRadius: frame.width * 0.12))
                        .contentShape(.rect)
                        .gesture(drag(frame).simultaneously(with: pinch))
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                HStack {
                    Image(systemName: "minus.magnifyingglass")
                    Slider(value: Binding { crop.zoom } set: { zoom(to: $0) }, in: 1 ... ImageCrop.maximumZoom)
                        .accessibilityLabel("Zoom")
                    Image(systemName: "plus.magnifyingglass")
                }
                .foregroundStyle(.secondary)
                Text("Drag the image to move it. The crop applies to all images of this wallpaper.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .bottomBar) { Button("Center") { crop = .centered }.disabled(crop == .centered) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(model.isWorking || crop == (project.phoneCrop ?? .centered))
                }
            }
        }
        .task {
            guard let entry = project.entries.first(where: { $0.id == model.current(project, at: Date())?.entryID })
                ?? project.effectiveLightEntry else { return }
            image = await model.original(of: entry, in: project.id).map { UIImage(cgImage: $0) }
        }
    }

    @ViewBuilder
    private func preview(_ frame: CGSize) -> some View {
        ZStack(alignment: .top) {
            Color.black
            if let image {
                let part = crop.rect(in: image.size, for: model.screen)
                let scale = frame.width / part.width
                Image(uiImage: image).resizable()
                    .frame(width: image.size.width * scale, height: image.size.height * scale)
                    .position(x: frame.width / 2 + (image.size.width / 2 - part.midX) * scale,
                              y: frame.height / 2 + (image.size.height / 2 - part.midY) * scale)
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
            // Where the clock of the lock screen covers the image.
            Text(Date.now, format: .dateTime.hour().minute())
                .font(.system(size: frame.width * 0.27, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.top, frame.height * 0.13)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func fitted(in size: CGSize) -> CGSize {
        let scale = min(size.width / model.screen.width, size.height / model.screen.height)
        return CGSize(width: model.screen.width * scale, height: model.screen.height * scale)
    }

    private func drag(_ frame: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard let image else { return }
                let part = crop.rect(in: image.size, for: model.screen)
                let scale = frame.width / part.width
                move(ImageCrop(x: part.midX / image.size.width - (value.translation.width - lastTranslation.width) / scale / image.size.width,
                               y: part.midY / image.size.height - (value.translation.height - lastTranslation.height) / scale / image.size.height,
                               zoom: crop.zoom))
                lastTranslation = value.translation
            }
            .onEnded { _ in lastTranslation = .zero }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                zoom(to: crop.zoom * value.magnification / lastMagnification)
                lastMagnification = value.magnification
            }
            .onEnded { _ in lastMagnification = 1 }
    }

    private func zoom(to zoom: Double) { move(ImageCrop(x: crop.x, y: crop.y, zoom: zoom)) }

    private func move(_ new: ImageCrop) {
        guard let image else { return }
        crop = new.normalized(in: image.size, for: model.screen)
    }

    private func save() {
        let crop = crop == .centered ? nil : crop
        dismiss()
        Task { await model.setCrop(crop, of: project.id) }
    }
}
