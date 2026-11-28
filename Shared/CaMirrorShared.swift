import Foundation

/// Values shared by the host app and the camera system extension.
enum CaMirrorShared {
    /// Name of the virtual camera as it appears in Zoom, Meet, FaceTime, etc.
    static let deviceName = "CaMirror Camera"
    static let deviceModel = "CaMirror Virtual Camera"
    /// Bundle identifier of the camera system extension.
    static let extensionBundleID = "com.ramazantutar.camirror.Camera"
    /// Four-character code of the custom CMIO stream property used to push settings
    /// from the app to the extension. On the extension side it is exposed as
    /// "4cc_<code>_glob_0000".
    static let settingsSelector = "cmst"
    /// Custom CMIO stream property carrying the Image mode picture. Written as
    /// "<imageID>\n<base64 JPEG>"; reading it returns the `imageID` the extension holds ("" = none).
    static let imageSelector = "cimg"
    /// Image mode pictures are fitted into this size before they're sent to the extension.
    static let imageMaxWidth = 1280
    static let imageMaxHeight = 720
    /// Longest loop recording, in seconds.
    static let maxRecordingSeconds = 15
}

/// Effects state the app sends to the virtual camera (JSON-encoded).
struct CameraSettings: Codable, Equatable {
    var mirror = false
    var frozen = false
    var looping = false
    var hidden = false
    /// Shows the picture chosen for Image mode instead of the camera.
    var showingImage = false
    /// `AVCaptureDevice.uniqueID` of the physical camera to relay. `nil` = first available.
    var sourceID: String?
    /// While `true`, the extension records frames for the loop clip.
    var recording = false
    /// `false` tells the extension to discard its recorded clip (Loop then uses the last seconds).
    var hasRecording = false

    init(mirror: Bool = false, frozen: Bool = false, looping: Bool = false, hidden: Bool = false,
         showingImage: Bool = false, sourceID: String? = nil, recording: Bool = false, hasRecording: Bool = false) {
        self.mirror = mirror
        self.frozen = frozen
        self.looping = looping
        self.hidden = hidden
        self.showingImage = showingImage
        self.sourceID = sourceID
        self.recording = recording
        self.hasRecording = hasRecording
    }

    // Lenient decoding so an older app or extension (missing keys) still works.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mirror = try c.decodeIfPresent(Bool.self, forKey: .mirror) ?? false
        frozen = try c.decodeIfPresent(Bool.self, forKey: .frozen) ?? false
        looping = try c.decodeIfPresent(Bool.self, forKey: .looping) ?? false
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        showingImage = try c.decodeIfPresent(Bool.self, forKey: .showingImage) ?? false
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID)
        recording = try c.decodeIfPresent(Bool.self, forKey: .recording) ?? false
        hasRecording = try c.decodeIfPresent(Bool.self, forKey: .hasRecording) ?? false
    }
}
