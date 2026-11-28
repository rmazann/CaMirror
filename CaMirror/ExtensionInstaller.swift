import Foundation
import SystemExtensions
import AppKit

/// Activates / deactivates the camera system extension.
final class ExtensionInstaller: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    @Published var status = ""

    override init() {
        super.init()
        // Activate on every launch: installs the camera the first time and replaces an older
        // extension after an app update (no-op when the same version is already active).
        DispatchQueue.main.async { self.install(quiet: true) }
    }

    func install(quiet: Bool = false) {
        if !quiet { status = "Installing camera extension…" }
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: CaMirrorShared.extensionBundleID,
                                                                 queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func uninstall() {
        status = "Removing camera extension…"
        let request = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: CaMirrorShared.extensionBundleID,
                                                                   queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func request(_ request: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        // Same build already active: nothing to update.
        if existing.bundleVersion == ext.bundleVersion
            && existing.bundleShortVersion == ext.bundleShortVersion { return .cancel }
        updatedExtension = true
        return .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        status = "Approve it in System Settings › General › Login Items & Extensions › Camera Extensions."
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed:
            status = "Done. Choose “\(CaMirrorShared.deviceName)” as the camera in your video app."
            if updatedExtension { relaunchAfterUpdate() }
        case .willCompleteAfterReboot: status = "Done. Restart your Mac to finish."
        @unknown default: status = "Done."
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        // Cancelling an identical replacement is expected, not an error.
        if (error as NSError).domain == OSSystemExtensionErrorDomain,
           (error as NSError).code == OSSystemExtensionError.requestCanceled.rawValue { return }
        status = "Error: \(error.localizedDescription)"
    }

    private var updatedExtension = false

    /// After the camera extension is updated, this process keeps a stale camera list (the preview
    /// can't find the new device), so start a fresh instance of the app once.
    private func relaunchAfterUpdate() {
        updatedExtension = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.activates = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, error in
                guard app != nil, error == nil else { return }   // keep running if the relaunch failed
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
    }
}
