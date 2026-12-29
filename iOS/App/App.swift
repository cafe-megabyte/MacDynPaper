import MacDynPaperKit
import SwiftUI

/// Prepares the wallpapers for the poster, which shows them.
@main struct IDynPaperApp: App {
    @State private var model = PhoneModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainView()
                .environment(model)
                .task { await model.prepare() }
                .onOpenURL { url in Task { await model.open(url) } }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.didBecomeActive()
            case .background: model.scheduleBackgroundRefresh()
            default: break
            }
        }
        .backgroundTask(.appRefresh(AppRefresh.taskIdentifier)) { await model.refreshInBackground() }
    }
}
