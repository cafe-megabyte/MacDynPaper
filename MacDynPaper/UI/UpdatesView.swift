import SwiftUI

/// The update settings in General (PLAN §18).
struct UpdatesView: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        LabeledContent("Version") { Text(verbatim: version) }
        Toggle(isOn: Binding(get: { updater.checksAutomatically }, set: updater.setChecksAutomatically)) {
            Text("Check for updates automatically")
            Text("Once a day MacDynPaper asks GitHub for a new version. The request contains only the version of the app, nothing about you or your Mac.")
        }
        Toggle(isOn: Binding(get: { updater.installsAutomatically }, set: updater.setInstallsAutomatically)) {
            Text("Install updates automatically")
            Text("In the background, while this window is closed.")
        }
        .disabled(!updater.checksAutomatically)
        LabeledContent("Last check") {
            HStack {
                Text(updater.lastCheck?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                Button("Check Now") { updater.checkForUpdates() }
            }
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
}
