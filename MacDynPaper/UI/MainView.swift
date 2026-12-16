import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            let selected = model.selectedProjectIDs
            if selected.count > 1 {
                ContentUnavailableView {
                    Label("\(selected.count) Wallpapers Selected", systemImage: "photo.stack")
                } description: {
                    Text("Right-click or Control-click the selection to export or delete them all at once, or to paste settings copied from another wallpaper. You can also drag it to the Finder.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .fileDrop { model.handleDrop($0, on: .newProjects) }
                .navigationTitle(Text("Wallpapers"))
            } else if let id = selected.first {
                ProjectView(projectID: id)
                    .id(id)
            } else {
                GeneralView()
            }
        }
        .alert(item: $model.alert) { info in
            Alert(title: Text(info.title), message: Text(info.message))
        }
        .alert(Text(verbatim: model.confirmation?.title ?? ""),
               isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
               presenting: model.confirmation) { info in
            Button(info.confirmTitle) { info.action() }
            if let alternative = info.alternative {
                Button(alternative.title) { alternative.action() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { info in
            Text(verbatim: info.message)
        }
    }
}
