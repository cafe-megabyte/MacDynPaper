import MacDynPaperKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: WallpaperProject?
    @State private var newName = ""
    @State private var deleting: [WallpaperProject] = []

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Label("Settings", systemImage: "gearshape")
                .tag(SidebarItem.settings)

            Section("Wallpapers") {
                ForEach(model.projects) { project in
                    row(project)
                        .tag(SidebarItem.project(project.id))
                        // Dragged to the Finder or another app, wallpapers become files (PLAN §16).
                        // The list takes the whole selection along if the row is part of it.
                        .itemProvider { model.itemProviderForDragging(project) }
                }
            }
        }
        .listStyle(.sidebar)
        // Right-click acts on the whole selection when the clicked row is part of it.
        .contextMenu(forSelectionType: SidebarItem.self) { items in
            menu(items)
        }
        .onDeleteCommand { askToDelete(model.selectedProjectIDs) }
        .onChange(of: model.selection) { old, new in
            // Settings is never part of a multiple selection.
            guard new.count > 1, new.contains(.settings) else { return }
            model.selection = old.contains(.settings) ? new.subtracting([.settings]) : [.settings]
        }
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
            deleteTitle,
            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
            presenting: deleting
        ) { projects in
            Button("Move to Trash", role: .destructive) { model.delete(projects.map(\.id)) }
        } message: { projects in
            let includesActive = projects.contains { $0.id == model.settings.activeProjectID }
            if projects.count == 1 {
                includesActive
                    ? Text("This is the active wallpaper. It stays on the desktop but will no longer be updated.")
                    : Text("The wallpaper project is moved to the Trash.")
            } else {
                includesActive
                    ? Text("One of them is the active wallpaper. It stays on the desktop but will no longer be updated.")
                    : Text("The wallpaper projects are moved to the Trash.")
            }
        }
    }

    private var deleteTitle: Text {
        deleting.count == 1
            ? Text("Delete “\(deleting[0].name)”?")
            : Text("Delete \(deleting.count) Wallpapers?")
    }

    private func row(_ project: WallpaperProject) -> some View {
        let isActive = project.id == model.settings.activeProjectID
        return Label {
            HStack {
                // Room for the star only once there is a favorite, and then in every row, so that
                // the names line up.
                if model.projects.contains(where: \.isFavorite) {
                    Image(systemName: "star")
                        .opacity(project.isFavorite ? 1 : 0)
                        .accessibilityLabel(Text("Favorite"))
                        .accessibilityHidden(!project.isFavorite)
                }
                Text(project.name)
                Spacer()
                if model.buildProgress[project.id] != nil {
                    ProgressView().controlSize(.small)
                }
            }
        } icon: {
            // Only the active wallpaper shows its mark; the others keep the empty slot so the names line up.
            // No explicit color: the sidebar tints icons and turns them white in the selected row.
            Image(systemName: "checkmark.circle.fill")
                .opacity(isActive ? 1 : 0)
                .accessibilityHidden(!isActive)
        }
        .help(isActive ? Text("Active wallpaper") : Text(verbatim: ""))
    }

    private func projects(_ items: Set<SidebarItem>) -> [WallpaperProject] {
        model.projects.filter { items.contains(.project($0.id)) }
    }

    @ViewBuilder
    private func menu(_ items: Set<SidebarItem>) -> some View {
        let selected = projects(items)
        if selected.count == 1, let project = selected.first {
            Button("Set Active") { model.setActive(project.id) }
                .disabled(project.id == model.settings.activeProjectID || !project.isActivatable)
            Button(project.isFavorite ? "Unmark as Favorite" : "Mark as Favorite") {
                model.setFavorite(!project.isFavorite, for: project.id)
            }
            Divider()
            Button("Rename…") {
                newName = project.name
                renaming = project
            }
            Button("Duplicate") { model.duplicate(project.id) }
            Button("Export…") { model.exportWithPanel([project.id]) }
                .disabled(project.entries.isEmpty)
            Divider()
            Button("Copy Settings") { model.copySettings(of: project.id) }
                .disabled(!model.canCopySettings([project.id]))
            pasteButton(selected)
            Button("Reset to Default…") { model.askToReset(project) }
                .disabled(!model.canReset(project))
            Divider()
            Button("Delete…", role: .destructive) { deleting = selected }
        } else if selected.count > 1 {
            let exportable = model.exportable(selected.map(\.id))
            Button("Export \(exportable.count) Wallpapers…") { model.exportWithPanel(exportable.map(\.id)) }
                .disabled(exportable.isEmpty)
            Divider()
            pasteButton(selected)
            Divider()
            Button("Delete \(selected.count) Wallpapers…", role: .destructive) { deleting = selected }
        }
    }

    private func pasteButton(_ projects: [WallpaperProject]) -> some View {
        let ids = projects.map(\.id)
        return Button("Paste Settings…") { model.askToPasteSettings(into: ids) }
            .disabled(!model.canPasteSettings(into: ids))
    }

    private func askToDelete(_ ids: [UUID]) {
        deleting = model.projects.filter { ids.contains($0.id) }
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
