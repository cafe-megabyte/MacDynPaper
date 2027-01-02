import SwiftUI

/// Cleaning up macOS' wallpaper cache, in General (PLAN §19).
struct StorageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Toggle(isOn: Binding(get: { model.settings.cleansWallpaperCache }, set: model.setCleansWallpaperCache)) {
            Text("Clean up the macOS wallpaper cache")
            Text("macOS keeps a large copy of every picture it has shown on the desktop and never deletes it. MacDynPaper deletes the copies of its own wallpapers that are no longer in use.")
        }
        if model.needsCacheAccess {
            HStack {
                Label("MacDynPaper needs your permission once to delete files in this cache.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Spacer()
                Button("Allow Access…") { model.requestCacheAccess() }
            }
        }
    }
}
