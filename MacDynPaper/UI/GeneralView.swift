import MacDynPaperKit
import SwiftUI

struct GeneralView: View {
    @Environment(AppModel.self) private var model
    @State private var openAtLogin = LoginItem.isEnabled

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Active wallpaper") {
                    Text(model.activeProject?.name ?? String(localized: "None"))
                }
                LabeledContent("State") { Text(stateText) }
                LabeledContent("Last update") { Text(dateText(model.lastUpdate)) }
                LabeledContent("Next update") { Text(dateText(model.nextUpdate)) }
                if let error = model.lastError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Spacer()
                    Button(model.isPaused ? "Resume" : "Pause") {
                        model.setPaused(!model.isPaused)
                    }
                }
            }

            Section("Startup") {
                Toggle("Open at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, enabled in
                        do { try LoginItem.setEnabled(enabled) } catch {
                            model.showAlert(String(localized: "Open at Login"), error.localizedDescription)
                        }
                        openAtLogin = LoginItem.isEnabled
                    }
                if LoginItem.requiresApproval {
                    HStack {
                        Text("macOS asks you to approve the login item.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open System Settings") { LoginItem.openSystemSettings() }
                    }
                }
            }

            Section("Appearance") {
                AppearanceView()
            }

            Section("Location") {
                LocationView()
            }
        }
        .formStyle(.grouped)
        .fileDrop { model.handleDrop($0, on: .newProjects) }
        .navigationTitle(Text("Settings"))
    }

    private var stateText: String {
        switch model.settings.pauseReason {
        case .user: String(localized: "Paused")
        case .invalidProject: String(localized: "Paused: the active wallpaper needs at least two images")
        case nil: model.activeProject == nil ? String(localized: "No active wallpaper") : String(localized: "Running")
        }
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
