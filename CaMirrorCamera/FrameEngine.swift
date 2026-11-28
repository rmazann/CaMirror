import Foundation
import AVFoundation
import CoreImage
import CoreVideo

/// Captures the selected physical camera and produces the virtual camera's frames.
///
/// Every captured frame is scaled (aspect-fill) into an internal 1280x720 buffer and kept in a
/// short ring buffer. A 30 fps timer then picks what to output, in this priority:
/// hidden (black) > image > frozen (one held frame) > loop > live, and applies the mirror flip at output time.
///
/// Loop plays either a recorded clip (up to `maxRecordingSeconds`, stored as JPEG to keep memory
/// low) or, without a recording, the last `instantLoopSeconds` of video, repeating it from
/// start to end.
final class FrameEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let stateQueue = DispatchQueue(label: "camirror.engine.state")
    private let captureQueue = DispatchQueue(label: "camirror.engine.capture")
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let width = Int(kOutputWidth), height = Int(kOutputHeight)
    private let fps = Int(kFrameRate)

    /// Seconds of recent video looped when there's no recorded clip.
    private let instantLoopSeconds = 2
    private var ringCapacity: Int { instantLoopSeconds * fps }
    private var maxRecordedFrames: Int { CaMirrorShared.maxRecordingSeconds * fps }

    // State below is only touched on `stateQueue`.
    private var settings = CameraSettings()
    private var running = false
    private var session: AVCaptureSession?
    private var latest: CVPixelBuffer?
    private var frozenFrame: CVPixelBuffer?
    private var ring: [CVPixelBuffer] = []
    private var recordedJPEGs: [Data] = []
    private var recordedClip: [CIImage]?
    private var loopClip: [CIImage]?
    private var loopIndex = 0
    private var timer: DispatchSourceTimer?
    /// The Image mode picture, already fitted onto a black 1280x720 frame (not mirrored,
    /// so text on it stays readable).
    private var imageFrame: CVPixelBuffer?

    /// Read on the capture queue to decide whether to encode frames.
    private let recordLock = NSLock()
    private var _isRecording = false
    private var isRecording: Bool {
        get { recordLock.lock(); defer { recordLock.unlock() }; return _isRecording }
        set { recordLock.lock(); _isRecording = newValue; recordLock.unlock() }
    }

    private lazy var storePool = Self.makePool(width: width, height: height,
                                               format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    private lazy var outputPool = Self.makePool(width: width, height: height,
                                                format: kCVPixelFormatType_32BGRA)
    private lazy var blackFrame: CVPixelBuffer? = {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, outputPool!, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        memset(base, 0, CVPixelBufferGetDataSize(buffer))
        for y in 0..<height { for x in 0..<width { base[y * rowBytes + x * 4 + 3] = 255 } }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }()

    // MARK: Public API (thread-safe)

    func start() {
        stateQueue.async {
            guard !self.running else { return }
            self.running = true
            self.startCapture()
            self.startTimer()
        }
    }

    func stop() {
        stateQueue.async {
            guard self.running else { return }
            self.running = false
            self.timer?.cancel(); self.timer = nil
            self.stopCapture()
            self.latest = nil
            self.ring.removeAll()
            self.frozenFrame = nil
            self.loopClip = nil
            // The recorded clip survives stream restarts; an unfinished recording is kept as-is.
        }
    }

    func apply(_ newSettings: CameraSettings) {
        stateQueue.async {
            let old = self.settings
            self.settings = newSettings
            extLog.info("settings mirror=\(newSettings.mirror) frozen=\(newSettings.frozen) loop=\(newSettings.looping) hidden=\(newSettings.hidden) image=\(newSettings.showingImage) rec=\(newSettings.recording) hasRec=\(newSettings.hasRecording)")

            // Recording first, so a "stop recording + start loop" update loops the new clip.
            if newSettings.recording && !old.recording { self.startRecording() }
            if !newSettings.recording && old.recording { self.finishRecording() }
            if !newSettings.hasRecording && !newSettings.recording && self.recordedClip != nil {
                self.recordedClip = nil
                if newSettings.looping { self.beginLoop() }
            }

            if newSettings.frozen && !old.frozen { self.frozenFrame = self.latest }
            if !newSettings.frozen { self.frozenFrame = nil }

            if newSettings.looping && (!old.looping || (old.recording && !newSettings.recording)) {
                self.beginLoop()
            }
            if !newSettings.looping { self.loopClip = nil }

            if newSettings.sourceID != old.sourceID && self.running {
                self.stopCapture()
                self.startCapture()
            }
        }
    }

    /// Replaces the Image mode picture (`nil` removes it). Returns `false` if the data
    /// isn't a decodable image.
    @discardableResult
    func setImage(_ jpeg: Data?) -> Bool {
        stateQueue.sync {
            guard let jpeg else { imageFrame = nil; return true }
            guard let image = CIImage(data: jpeg, options: [.applyOrientationProperty: true]),
                  !image.extent.isEmpty, let pool = outputPool else { return false }
            let canvas = CGRect(x: 0, y: 0, width: width, height: height)
            let fitted = aspectFit(image).composited(over: CIImage(color: .black).cropped(to: canvas))
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            guard let buffer else { return false }
            ciContext.render(fitted, to: buffer, bounds: canvas, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            imageFrame = buffer
            return true
        }
    }

    // MARK: Recording

    private func startRecording() {
        recordedJPEGs.removeAll(keepingCapacity: true)
        isRecording = true
        extLog.info("recording started")
    }

    private func finishRecording() {
        guard isRecording else { return }
        isRecording = false
        // Need at least a second of video for a usable loop.
        if recordedJPEGs.count >= fps {
            recordedClip = recordedJPEGs.compactMap { CIImage(data: $0) }
        }
        extLog.info("recording finished: \(self.recordedJPEGs.count) frames")
        recordedJPEGs.removeAll()
    }

    // MARK: Capture

    private func startCapture() {
        guard let device = Self.sourceDevice(preferredID: settings.sourceID) else {
            extLog.error("no physical camera available")
            return
        }
        let session = AVCaptureSession()
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { return }
            session.addInput(input)
        } catch {
            extLog.error("camera input failed: \(error.localizedDescription)")
            return
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                    kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: captureQueue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        self.session = session
        extLog.info("capturing from \(device.localizedName, privacy: .public)")
    }

    private func stopCapture() {
        session?.stopRunning()
        session = nil
    }

    private static func sourceDevice(preferredID: String?) -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified)
        let candidates = discovery.devices.filter {
            $0.localizedName != CaMirrorShared.deviceName && $0.modelID != CaMirrorShared.deviceModel
        }
        if let preferredID, let match = candidates.first(where: { $0.uniqueID == preferredID }) {
            return match
        }
        return candidates.first
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer),
              let pool = storePool else { return }
        var copy: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &copy)
        guard let copy else { return }
        ciContext.render(aspectFill(CIImage(cvPixelBuffer: source)), to: copy)

        var jpeg: Data?
        if isRecording, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) {
            jpeg = ciContext.jpegRepresentation(
                of: CIImage(cvPixelBuffer: copy), colorSpace: colorSpace,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.8])
        }

        stateQueue.async {
            guard self.running else { return }
            self.latest = copy
            if self.settings.frozen && self.frozenFrame == nil { self.frozenFrame = copy }

            if let jpeg, self.isRecording {
                self.recordedJPEGs.append(jpeg)
                if self.recordedJPEGs.count >= self.maxRecordedFrames {
                    self.finishRecording()
                    if self.settings.looping { self.beginLoop() }
                }
            }

            // While looping the clip is already captured; stop growing the ring to save memory.
            if !self.settings.looping {
                self.ring.append(copy)
                if self.ring.count > self.ringCapacity { self.ring.removeFirst(self.ring.count - self.ringCapacity) }
            } else if self.loopClip == nil {
                self.ring.append(copy)
                if self.ring.count >= self.fps { self.beginLoop() }
            }
        }
    }

    private func aspectFill(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let scale = max(CGFloat(width) / extent.width, CGFloat(height) / extent.height)
        let scaledW = extent.width * scale, scaledH = extent.height * scale
        let transform = CGAffineTransform(translationX: -(scaledW - CGFloat(width)) / 2,
                                          y: -(scaledH - CGFloat(height)) / 2)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -extent.origin.x, y: -extent.origin.y)
        return image.transformed(by: transform)
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Scales the whole image to fit inside the output, centred (letterboxed).
    private func aspectFit(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let scale = min(CGFloat(width) / extent.width, CGFloat(height) / extent.height)
        let transform = CGAffineTransform(translationX: (CGFloat(width) - extent.width * scale) / 2,
                                          y: (CGFloat(height) - extent.height * scale) / 2)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -extent.origin.x, y: -extent.origin.y)
        return image.transformed(by: transform)
    }

    // MARK: Loop

    /// Picks the clip to loop: the recorded one if any, otherwise the most recent frames.
    /// Without enough recent video yet, the loop starts once it has (see `captureOutput`).
    private func beginLoop() {
        loopIndex = 0
        if let recordedClip, recordedClip.count >= fps {
            loopClip = recordedClip
        } else if ring.count >= fps {
            loopClip = ring.map { CIImage(cvPixelBuffer: $0) }
            ring.removeAll()
        } else {
            loopClip = nil
        }
    }

    /// Plays the clip from start to end, then starts over.
    private func nextLoopImage(_ clip: [CIImage]) -> CIImage {
        let k = loopIndex % clip.count
        loopIndex = (k + 1) % clip.count
        return clip[k]
    }

    // MARK: Output

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now(), repeating: .nanoseconds(Int(NSEC_PER_SEC) / fps),
                       leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.emitFrame() }
        timer.resume()
        self.timer = timer
    }

    private func emitFrame() {
        guard running, let frame = composeFrame() else { return }
        onFrame?(frame)
    }

    private func composeFrame() -> CVPixelBuffer? {
        if settings.hidden { return blackFrame }
        if settings.showingImage { return imageFrame ?? blackFrame }

        var image: CIImage?
        if settings.frozen {
            image = (frozenFrame ?? latest).map { CIImage(cvPixelBuffer: $0) }
        } else if settings.looping, let clip = loopClip, clip.count > 1 {
            image = nextLoopImage(clip)
        } else {
            image = latest.map { CIImage(cvPixelBuffer: $0) }
        }
        guard var image, let pool = outputPool else { return blackFrame }

        if settings.mirror {
            image = image.transformed(by: CGAffineTransform(scaleX: -1, y: 1)
                .translatedBy(x: -CGFloat(width), y: 0))
        }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output)
        guard let output else { return nil }
        ciContext.render(image, to: output, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                         colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return output
    }

    private static func makePool(width: Int, height: Int, format: OSType) -> CVPixelBufferPool? {
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        return pool
    }
}
