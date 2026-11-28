import SwiftUI
import AVFoundation

/// Shows what the CaMirror virtual camera is outputting (i.e. what others see).
final class PreviewController: ObservableObject {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camirror.preview")
    @Published var running = false
    @Published var message: String?
    private var wanted = false
    private var connectObserver: NSObjectProtocol?

    init() {
        // The virtual camera can appear after the app starts (first install or an extension
        // update); retry the preview when it does.
        connectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.wanted, !self.running else { return }
            self.queue.async { self.configureAndRun() }
        }
    }

    func start() {
        wanted = true
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                DispatchQueue.main.async { self.message = "Camera access denied." }
                return
            }
            self.queue.async { self.configureAndRun() }
        }
    }

    func stop() {
        wanted = false
        queue.async {
            self.session.stopRunning()
            DispatchQueue.main.async { self.running = false }
        }
    }

    private func configureAndRun() {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video,
                                                         position: .unspecified)
        guard let device = discovery.devices.first(where: { $0.localizedName == CaMirrorShared.deviceName }) else {
            DispatchQueue.main.async { self.message = "Virtual camera not found. Install the extension first." }
            return
        }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        session.commitConfiguration()
        session.startRunning()
        DispatchQueue.main.async {
            self.running = true
            self.message = nil
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
