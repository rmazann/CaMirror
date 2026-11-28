import SwiftUI

enum CameraMode: CaseIterable {
    case live, freeze, loop, image, hide

    var title: String {
        switch self {
        case .live: "Live"
        case .freeze: "Freeze"
        case .loop: "Loop"
        case .image: "Image"
        case .hide: "Hide"
        }
    }

    var symbol: String {
        switch self {
        case .live: "video"
        case .freeze: "snowflake"
        case .loop: "repeat"
        case .image: "photo"
        case .hide: "eye.slash"
        }
    }

    var shortcut: String? {
        switch self {
        case .live: "⌥⌘G"
        case .freeze: "⌥⌘F"
        case .loop: "⌥⌘L"
        case .image: "⌥⌘I"
        case .hide: "⌥⌘H"
        }
    }
}

extension AppState {
    var mode: CameraMode {
        get {
            if settings.hidden { return .hide }
            if settings.showingImage { return .image }
            if settings.frozen { return .freeze }
            if settings.looping { return .loop }
            return .live
        }
        set {
            var s = settings
            s.frozen = newValue == .freeze
            s.looping = newValue == .loop
            s.hidden = newValue == .hide
            s.showingImage = newValue == .image
            settings = s
        }
    }

    /// Hotkey behaviour: pressing a mode's shortcut again returns to Live.
    func toggle(_ target: CameraMode) {
        mode = (mode == target) ? .live : target
    }
}

/// The dropdown panel shown from the menu bar icon.
struct MenuPanel: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var preview: PreviewController
    @EnvironmentObject var installer: ExtensionInstaller
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    /// The app stays menu-bar-only (no Dock icon). Accessory apps can't simply activate their
    /// windows, so the settings window is ordered to the front explicitly.
    private func openSettingsWindow() {
        dismiss()
        openSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let window = NSApp.windows.first(where: { $0.title.contains("Settings") && $0.isVisible }) else { return }
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.center()
            window.orderFrontRegardless()
            window.makeKey()
            NSApp.activate()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            previewArea
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, 8)

            ForEach(CameraMode.allCases, id: \.self) { mode in
                ModeRow(mode: mode, selected: state.mode == mode) {
                    if mode == .image && state.image == nil { state.chooseImage() } else { state.mode = mode }
                }
                if mode == .loop && (state.mode == .loop || state.isRecording) {
                    LoopRecordRow()
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if mode == .image && (state.mode == .image || state.imageError != nil) {
                    ImageRow()
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            SectionDivider()

            ToggleRow(symbol: "arrow.left.and.right", title: "Mirror image",
                      shortcut: "⌥⌘R", isOn: $state.settings.mirror)
            ToggleRow(symbol: state.micMuted ? "mic.slash" : "mic", title: "Mute microphone",
                      shortcut: "⌥⌘M",
                      isOn: Binding(get: { state.micMuted }, set: { _ in state.toggleMic() }))
            if let micError = state.micError {
                Text(micError).font(.caption).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            }

            SectionDivider()

            HStack(spacing: 10) {
                RowIcon(symbol: "web.camera", active: false)
                Text("Camera").font(.system(size: 13))
                Spacer()
                Picker("", selection: $state.settings.sourceID) {
                    Text("Automatic").tag(String?.none)
                    ForEach(state.sources) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)

            ToggleRow(symbol: "power", title: "Open at login",
                      isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
            if let loginError = state.loginError {
                Text(loginError).font(.caption).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            }

            SectionDivider()

            Button(action: openSettingsWindow) { MenuTextRow(title: "Open CaMirror…") }
                .buttonStyle(.plain)
            Button { NSApp.terminate(nil) } label: { MenuTextRow(title: "Quit CaMirror") }
                .buttonStyle(.plain)
        }
        .padding(.bottom, 6)
        .frame(width: 330)
        .animation(.easeOut(duration: 0.15), value: state.mode == .loop || state.isRecording)
        .animation(.easeOut(duration: 0.15), value: state.mode == .image)
        .onAppear {
            state.refreshSources()
            preview.start()
        }
        .onDisappear { preview.stop() }
    }

    @ViewBuilder private var previewArea: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.black)
            if preview.running {
                CameraPreview(session: preview.session)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "video.slash").font(.title2)
                    Text(preview.message ?? "Starting camera…").font(.caption).multilineTextAlignment(.center)
                    if !state.cameraConnected {
                        Button("Install Camera") { installer.install() }.controlSize(.small)
                        if !installer.status.isEmpty {
                            Text(installer.status).font(.caption2).multilineTextAlignment(.center)
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            StatusBadge(mode: state.mode).padding(8)
        }
        .frame(width: 318, height: 179)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Rows

private struct StatusBadge: View {
    let mode: CameraMode

    private var color: Color {
        switch mode {
        case .live: .green
        case .freeze: .cyan
        case .loop: .orange
        case .image: .purple
        case .hide: .red
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(mode.title).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.black.opacity(0.5), in: Capsule())
    }
}

/// Plain hover-highlighted row, like a native menu item.
private struct RowChrome: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(hovering ? Color.primary.opacity(0.07) : .clear))
            .onHover { hovering = $0 }
            .padding(.horizontal, 6)
    }
}

private struct ModeRow: View {
    let mode: CameraMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RowIcon(symbol: mode.symbol, active: selected)
                Text(mode.title).font(.system(size: 13))
                Spacer()
                if let shortcut = mode.shortcut {
                    Text(shortcut).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                RadioDot(selected: selected)
            }
            .modifier(RowChrome())
        }
        .buttonStyle(.plain)
    }
}

/// Small native-looking radio button.
private struct RadioDot: View {
    let selected: Bool

    var body: some View {
        ZStack {
            if selected {
                Circle().fill(Color.accentColor)
                Circle().fill(.white).frame(width: 5, height: 5)
            } else {
                Circle().strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1)
            }
        }
        .frame(width: 14, height: 14)
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

/// Under "Loop": record a clip to loop, or re-record / delete the existing one.
private struct LoopRecordRow: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 8) {
            if let start = state.recordingStartedAt {
                TimelineView(.periodic(from: start, by: 0.5)) { context in
                    let elapsed = min(Int(context.date.timeIntervalSince(start)), CaMirrorShared.maxRecordingSeconds)
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text("Recording \(Self.format(elapsed)) / \(Self.format(CaMirrorShared.maxRecordingSeconds))")
                            .font(.system(size: 12)).monospacedDigit()
                    }
                }
                Spacer()
                SmallButton(title: "Stop", symbol: "stop.fill", tint: .red) { state.stopRecording() }
            } else if let duration = state.recordedDuration {
                Image(systemName: "film").font(.system(size: 11)).foregroundStyle(.secondary)
                Text("Clip \(Self.format(Int(duration.rounded())))")
                    .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                SmallButton(title: "Record again", symbol: "record.circle", tint: .red) { state.startRecording() }
                SmallButton(title: nil, symbol: "trash", tint: .secondary) { state.deleteRecording() }
                    .help("Delete clip (Loop then repeats the last 2 seconds)")
            } else {
                Text("Loops the last 2 seconds")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                Spacer()
                SmallButton(title: "Record", symbol: "record.circle", tint: .red) { state.startRecording() }
                Text("⌥⌘E").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.leading, 44)
        .padding(.trailing, 16)
        .frame(height: 26)
    }

    static func format(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Under "Image": the chosen picture, with buttons to change or remove it.
private struct ImageRow: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 8) {
            if let error = state.imageError {
                Text(error).font(.system(size: 12)).foregroundStyle(.red).lineLimit(1)
                Spacer()
                SmallButton(title: "Choose…", symbol: "photo", tint: .secondary) { state.chooseImage() }
            } else if let image = state.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                Text("Shown instead of your camera")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                SmallButton(title: "Change", symbol: "photo", tint: .secondary) { state.chooseImage() }
                SmallButton(title: nil, symbol: "trash", tint: .secondary) { state.removeImage() }
                    .help("Remove picture")
            } else {
                Text("No picture chosen").font(.system(size: 12)).foregroundStyle(.tertiary)
                Spacer()
                SmallButton(title: "Choose…", symbol: "photo", tint: .secondary) { state.chooseImage() }
            }
        }
        .padding(.leading, 44)
        .padding(.trailing, 16)
        .frame(height: 26)
    }
}

private struct SmallButton: View {
    let title: String?
    let symbol: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(tint)
                if let title { Text(title) }
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(hovering ? 0.14 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ToggleRow: View {
    let symbol: String
    let title: String
    var shortcut: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 10) {
                RowIcon(symbol: symbol, active: isOn)
                Text(title).font(.system(size: 13))
                Spacer()
                if let shortcut {
                    Text(shortcut).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                Toggle("", isOn: $isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            .modifier(RowChrome())
        }
        .buttonStyle(.plain)
    }
}

private struct MenuTextRow: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(RowChrome())
    }
}

private struct RowIcon: View {
    let symbol: String
    let active: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13))
            .foregroundStyle(active ? Color.accentColor : .secondary)
            .frame(width: 18)
    }
}

private struct SectionDivider: View {
    var body: some View {
        Divider().padding(.horizontal, 16).padding(.vertical, 5)
    }
}
