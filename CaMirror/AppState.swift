import Foundation
import AVFoundation
import Combine
import Carbon.HIToolbox
import ServiceManagement
import AppKit
import ImageIO
import UniformTypeIdentifiers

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

    /// The Image mode picture (already fitted to 1280x720 JPEG), kept across launches.
    @Published private(set) var image: NSImage?
    @Published var imageError: String?
    private var imageJPEG: Data?
    private var imageID = ""

    var isRecording: Bool { recordingStartedAt != nil }
    private var recordingLimitTimer: Timer?

    private let muter = MicMuter()
    private var heartbeat: Timer?
    private var observers: [NSObjectProtocol] = []
    private static let defaultsKey = "cameraSettings"
    private static let imageIDKey = "imageID"
    private static var imageURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("ImageMode.jpg")
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(CameraSettings.self, from: data) {
            // Freeze/loop/hide are momentary; only keep mirror and the source camera.
            settings = CameraSettings(mirror: saved.mirror, sourceID: saved.sourceID)
        } else {
            settings = CameraSettings()
        }
        loadSavedImage()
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
        HotKeys.shared.register(keyCode: kVK_ANSI_I, modifiers: mods) { [weak self] in self?.toggleImageMode() }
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

    // MARK: Image mode

    /// Hotkey: switches to Image mode (asking for a picture if there's none yet), or back to Live.
    func toggleImageMode() {
        if mode == .image { mode = .live; return }
        if image == nil { chooseImage() } else { mode = .image }
    }

    /// Asks for a picture and, if one is chosen, switches to Image mode.
    func chooseImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose a picture to show instead of your camera"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            guard let jpeg = Self.fittedJPEG(from: url) else {
                self.imageError = "That file couldn't be opened as a picture."
                return
            }
            self.imageError = nil
            try? FileManager.default.createDirectory(at: Self.imageURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? jpeg.write(to: Self.imageURL, options: .atomic)
            self.setImage(jpeg, id: UUID().uuidString)
            self.mode = .image
        }
    }

    func removeImage() {
        try? FileManager.default.removeItem(at: Self.imageURL)
        setImage(nil, id: "")
        if mode == .image { mode = .live }
    }

    private func loadSavedImage() {
        guard let jpeg = try? Data(contentsOf: Self.imageURL) else { return }
        setImage(jpeg, id: UserDefaults.standard.string(forKey: Self.imageIDKey) ?? UUID().uuidString)
    }

    private func setImage(_ jpeg: Data?, id: String) {
        imageJPEG = jpeg
        imageID = id
        image = jpeg.flatMap { NSImage(data: $0) }
        UserDefaults.standard.set(id, forKey: Self.imageIDKey)
        VirtualCameraLink.sendImage(id: id, jpeg: jpeg)
    }

    /// Decodes any image file and fits it into 1280x720 as a JPEG (respecting EXIF orientation).
    private static func fittedJPEG(from url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: CaMirrorShared.imageMaxWidth,
        ]
        guard var cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // Max pixel size bounds the long side; tall pictures may still be taller than 720.
        if cgImage.height > CaMirrorShared.imageMaxHeight {
            let scale = CGFloat(CaMirrorShared.imageMaxHeight) / CGFloat(cgImage.height)
            let w = max(1, Int(CGFloat(cgImage.width) * scale)), h = CaMirrorShared.imageMaxHeight
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let scaled = ctx.makeImage() else { return nil }
            cgImage = scaled
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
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
        // Picture first, so switching to Image mode never shows a stale or missing picture.
        if let held = VirtualCameraLink.currentImageID(), held != (imageJPEG == nil ? "" : imageID) {
            VirtualCameraLink.sendImage(id: imageID, jpeg: imageJPEG)
        }
        let ok = VirtualCameraLink.send(settings)
        if ok != cameraConnected { cameraConnected = ok }
    }
}
