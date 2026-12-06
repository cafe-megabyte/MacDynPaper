import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            switch model.selection {
            case .project(let id) where model.project(id) != nil:
                ProjectView(projectID: id)
                    .id(id)
            default:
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
            Button("Cancel", role: .cancel) {}
        } message: { info in
            Text(verbatim: info.message)
        }
    }
}
