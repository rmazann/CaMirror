import SwiftUI

@main
struct CaMirrorApp: App {
    @StateObject private var state = AppState()
    @StateObject private var installer = ExtensionInstaller()
    @StateObject private var preview = PreviewController()

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environmentObject(state)
                .environmentObject(installer)
                .environmentObject(preview)
        } label: {
            Image(nsImage: MenuBarIcon.image(mode: state.mode, micMuted: state.micMuted))
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(state)
                .environmentObject(installer)
        }
    }
}

/// Opened from "Open CaMirror…": camera extension install / removal.
struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var installer: ExtensionInstaller

    var body: some View {
        Form {
            Section("Virtual camera") {
                HStack {
                    Circle().fill(state.cameraConnected ? .green : .orange).frame(width: 8, height: 8)
                    Text(state.cameraConnected ? "“\(CaMirrorShared.deviceName)” is installed and running"
                                               : "Virtual camera not installed / not running")
                }
                HStack {
                    Button("Install Camera") { installer.install() }
                    Button("Uninstall") { installer.uninstall() }
                }
                if !installer.status.isEmpty {
                    Text(installer.status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { state.launchAtLogin },
                                                       set: { state.setLaunchAtLogin($0) }))
                if let loginError = state.loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Keyboard shortcuts (work in any app)") {
                LabeledContent("Live", value: "⌥⌘G")
                LabeledContent("Freeze", value: "⌥⌘F")
                LabeledContent("Loop", value: "⌥⌘L")
                LabeledContent("Record loop", value: "⌥⌘E")
                LabeledContent("Image", value: "⌥⌘I")
                LabeledContent("Hide", value: "⌥⌘H")
                LabeledContent("Mirror image", value: "⌥⌘R")
                LabeledContent("Mute microphone", value: "⌥⌘M")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
