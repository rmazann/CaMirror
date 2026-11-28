import Foundation
import AVFoundation
import Combine
import Carbon.HIToolbox
import ServiceManagement

struct SourceCamera: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Central state: effect toggles, camera choice, mic mute. Persists to UserDefaults and
/// pushes every change to the virtual camera extension.
final class AppState: ObservableObject {
    @Published var settings: CameraSettings { didSet { settingsChanged() } }
    @Published var micMuted = false
    @Published var micError: String?
    @Published var cameraConnected = false
    @Published var sources: [SourceCamera] = []
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?
    /// When the current loop recording started (nil = not recording).
    @Published var recordingStartedAt: Date?
    /// Length of the recorded loop clip (nil = none; Loop uses the last seconds instead).
    @Published var recordedDuration: TimeInterval?

    var isRecording: Bool { recordingStartedAt != nil }
    private var recordingLimitTimer: Timer?

    private let muter = MicMuter()
    private var heartbeat: Timer?
    private var observers: [NSObjectProtocol] = []
    private static let defaultsKey = "cameraSettings"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(CameraSettings.self, from: data) {
            // Freeze/loop/hide are momentary; only keep mirror and the source camera.
            settings = CameraSettings(mirror: saved.mirror, sourceID: saved.sourceID)
        } else {
            settings = CameraSettings()
        }
        refreshSources()
        registerHotKeys()
        // Re-send periodically so a freshly (re)started extension picks up current state.
        heartbeat = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.push() }
        push()
        for name in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshSources()
            })
        }
    }

    deinit {
        if micMuted { muter.setMuted(false) }
    }

    func toggleMic() {
        let target = !micMuted
        if muter.setMuted(target) {
            micMuted = target
            micError = nil
        } else {
            micError = "This microphone can't be muted."
        }
    }

    private func registerHotKeys() {
        let mods = cmdKey | optionKey
        HotKeys.shared.register(keyCode: kVK_ANSI_G, modifiers: mods) { [weak self] in self?.mode = .live }
        HotKeys.shared.register(keyCode: kVK_ANSI_F, modifiers: mods) { [weak self] in self?.toggle(.freeze) }
        HotKeys.shared.register(keyCode: kVK_ANSI_L, modifiers: mods) { [weak self] in self?.toggle(.loop) }
        HotKeys.shared.register(keyCode: kVK_ANSI_H, modifiers: mods) { [weak self] in self?.toggle(.hide) }
        HotKeys.shared.register(keyCode: kVK_ANSI_M, modifiers: mods) { [weak self] in self?.toggleMic() }
        HotKeys.shared.register(keyCode: kVK_ANSI_E, modifiers: mods) { [weak self] in self?.toggleRecording() }
        HotKeys.shared.register(keyCode: kVK_ANSI_R, modifiers: mods) { [weak self] in self?.settings.mirror.toggle() }
    }

    // MARK: Loop recording

    /// Starts recording a loop clip, or stops it and starts looping the clip.
    func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    func startRecording() {
        guard !isRecording else { return }
        var s = settings
        s.recording = true
        s.looping = false   // record what's live
        settings = s
        recordingStartedAt = Date()
        recordingLimitTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(CaMirrorShared.maxRecordingSeconds),
                                                   repeats: false) { [weak self] _ in self?.stopRecording() }
    }

    func stopRecording() {
        guard let start = recordingStartedAt else { return }
        recordingLimitTimer?.invalidate()
        recordingLimitTimer = nil
        recordingStartedAt = nil
        let duration = min(Date().timeIntervalSince(start), TimeInterval(CaMirrorShared.maxRecordingSeconds))
        guard duration >= 1 else {
            // Too short to loop; drop it.
            settings.recording = false
            return
        }
        recordedDuration = duration
        var s = settings
        s.recording = false
        s.hasRecording = true
        s.frozen = false
        s.hidden = false
        s.looping = true
        settings = s
    }

    func deleteRecording() {
        if isRecording { recordingLimitTimer?.invalidate(); recordingStartedAt = nil }
        recordedDuration = nil
        var s = settings
        s.recording = false
        s.hasRecording = false
        settings = s
    }

    /// Registers / unregisters the app as a login item (System Settings › General › Login Items).
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if enabled && SMAppService.mainApp.status == .requiresApproval {
            loginError = "Allow CaMirror in System Settings › General › Login Items."
        }
    }

    func refreshSources() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified)
        sources = discovery.devices
            .filter { $0.localizedName != CaMirrorShared.deviceName }
            .map { SourceCamera(id: $0.uniqueID, name: $0.localizedName) }
    }

    private func settingsChanged() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        push()
    }

    private func push() {
        let ok = VirtualCameraLink.send(settings)
        if ok != cameraConnected { cameraConnected = ok }
    }
}
