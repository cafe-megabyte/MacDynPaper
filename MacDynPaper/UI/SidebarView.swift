import MacDynPaperKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: WallpaperProject?
    @State private var newName = ""
    @State private var deleting: WallpaperProject?

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Label("General", systemImage: "gearshape")
                .tag(SidebarItem.general)

            Section("Wallpapers") {
                ForEach(model.projects) { project in
                    row(project)
                        .tag(SidebarItem.project(project.id))
                        .contextMenu { menu(project) }
                }
            }
        }
        .listStyle(.sidebar)
        // Every dropped file becomes a wallpaper of its own (PLAN §12).
        .fileDrop { model.handleDrop($0, on: .newProjects) }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("New Empty Wallpaper") { model.createEmptyProject() }
                    Button("Import Dynamic Wallpaper…") { model.importWithPanel() }
                } label: {
                    Label("Add Wallpaper", systemImage: "plus")
                }
            }
        }
        .sheet(item: $renaming) { project in
            RenameSheet(name: $newName) {
                model.rename(project.id, to: newName)
                renaming = nil
            } cancel: {
                renaming = nil
            }
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { project in
            Button("Move to Trash", role: .destructive) { model.delete(project.id) }
        } message: { project in
            if project.id == model.settings.activeProjectID {
                Text("This is the active wallpaper. It stays on the desktop but will no longer be updated.")
            } else {
                Text("The wallpaper project is moved to the Trash.")
            }
        }
    }

    private func row(_ project: WallpaperProject) -> some View {
        let isActive = project.id == model.settings.activeProjectID
        return Label {
            HStack {
                Text(project.name)
                Spacer()
                if model.buildProgress[project.id] != nil {
                    ProgressView().controlSize(.small)
                }
            }
        } icon: {
            // No explicit color: the sidebar tints icons and turns them white in the selected row.
            Image(systemName: isActive ? "checkmark.circle.fill" : "photo.stack")
        }
        .help(isActive ? Text("Active wallpaper") : Text(verbatim: ""))
    }

    @ViewBuilder
    private func menu(_ project: WallpaperProject) -> some View {
        Button("Set Active") { model.setActive(project.id) }
            .disabled(project.id == model.settings.activeProjectID || !project.isActivatable)
        Divider()
        Button("Rename…") {
            newName = project.name
            renaming = project
        }
        Button("Duplicate") { model.duplicate(project.id) }
        Divider()
        Button("Delete…", role: .destructive) { deleting = project }
    }
}

private struct RenameSheet: View {
    @Binding var name: String
    var save: () -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Wallpaper").font(.headline)
            TextField("Name", text: $name)
                .frame(width: 280)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: save)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}
