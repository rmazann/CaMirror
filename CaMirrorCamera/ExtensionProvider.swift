import Foundation
import CoreMediaIO
import IOKit.audio
import os

let kOutputWidth: Int32 = 1280
let kOutputHeight: Int32 = 720
let kFrameRate: Int32 = 30
let kSettingsProperty = CMIOExtensionProperty(rawValue: "4cc_\(CaMirrorShared.settingsSelector)_glob_0000")
let kImageProperty = CMIOExtensionProperty(rawValue: "4cc_\(CaMirrorShared.imageSelector)_glob_0000")
let extLog = Logger(subsystem: CaMirrorShared.extensionBundleID, category: "camera")

// MARK: - Device

final class ExtensionDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var streamSource: ExtensionStreamSource!
    let engine = FrameEngine()

    init(localizedName: String) {
        super.init()
        let deviceID = UUID(uuidString: "6B1E3C2A-9D4F-4E8B-A7C1-2F5D8E0B9A31")!
        device = CMIOExtensionDevice(localizedName: localizedName, deviceID: deviceID,
                                     legacyDeviceID: nil, source: self)

        var formatDescription: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault,
                                       codecType: kCVPixelFormatType_32BGRA,
                                       width: kOutputWidth, height: kOutputHeight,
                                       extensions: nil,
                                       formatDescriptionOut: &formatDescription)
        let frameDuration = CMTime(value: 1, timescale: kFrameRate)
        let format = CMIOExtensionStreamFormat(formatDescription: formatDescription!,
                                               maxFrameDuration: frameDuration,
                                               minFrameDuration: frameDuration,
                                               validFrameDurations: nil)
        let streamID = UUID(uuidString: "0C7A5B9E-3F21-4D6A-8E4B-7A9C1D2E3F40")!
        streamSource = ExtensionStreamSource(localizedName: "CaMirror.Video", streamID: streamID,
                                             streamFormat: format, engine: engine)
        do {
            try device.addStream(streamSource.stream)
        } catch {
            fatalError("Failed to add stream: \(error.localizedDescription)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let props = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { props.transportType = kIOAudioDeviceTransportTypeVirtual }
        if properties.contains(.deviceModel) { props.model = CaMirrorShared.deviceModel }
        return props
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}
}

// MARK: - Stream

final class ExtensionStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let streamFormat: CMIOExtensionStreamFormat
    private let engine: FrameEngine
    private var settingsJSON = "{}"
    /// ID of the Image mode picture the engine holds ("" = none).
    private var imageID = ""

    init(localizedName: String, streamID: UUID, streamFormat: CMIOExtensionStreamFormat,
         engine: FrameEngine) {
        self.streamFormat = streamFormat
        self.engine = engine
        super.init()
        stream = CMIOExtensionStream(localizedName: localizedName, streamID: streamID,
                                     direction: .source, clockType: .hostTime, source: self)
        engine.onFrame = { [weak self] pixelBuffer in self?.send(pixelBuffer) }
    }

    var formats: [CMIOExtensionStreamFormat] { [streamFormat] }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, kSettingsProperty, kImageProperty]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { props.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { props.frameDuration = CMTime(value: 1, timescale: kFrameRate) }
        if properties.contains(kSettingsProperty) {
            props.setPropertyState(CMIOExtensionPropertyState(value: settingsJSON as NSString),
                                   forProperty: kSettingsProperty)
        }
        if properties.contains(kImageProperty) {
            props.setPropertyState(CMIOExtensionPropertyState(value: imageID as NSString),
                                   forProperty: kImageProperty)
        }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let state = streamProperties.propertiesDictionary[kSettingsProperty],
           let json = state.value as? String,
           let data = json.data(using: .utf8),
           let settings = try? JSONDecoder().decode(CameraSettings.self, from: data) {
            settingsJSON = json
            engine.apply(settings)
        }
        if let state = streamProperties.propertiesDictionary[kImageProperty],
           let payload = state.value as? String {
            let parts = payload.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let id = parts.first.map(String.init) ?? ""
            let jpeg = parts.count > 1 ? Data(base64Encoded: String(parts[1])) : nil
            if engine.setImage(jpeg) {
                imageID = jpeg == nil ? "" : id
            } else {
                imageID = ""
            }
            extLog.info("image set id=\(self.imageID, privacy: .public) bytes=\(jpeg?.count ?? 0)")
        }
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
    func startStream() throws { engine.start() }
    func stopStream() throws { engine.stop() }

    private func send(_ pixelBuffer: CVPixelBuffer) {
        var formatDescription: CMFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                           imageBuffer: pixelBuffer,
                                                           formatDescriptionOut: &formatDescription) == noErr,
              let formatDescription else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: kFrameRate),
                                        presentationTimeStamp: now, decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
                                                 dataReady: true, makeDataReadyCallback: nil, refcon: nil,
                                                 formatDescription: formatDescription, sampleTiming: &timing,
                                                 sampleBufferOut: &sampleBuffer) == noErr,
              let sampleBuffer else { return }
        stream.send(sampleBuffer, discontinuity: [],
                    hostTimeInNanoseconds: UInt64(now.seconds * Double(NSEC_PER_SEC)))
    }
}

// MARK: - Provider

final class ExtensionProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var deviceSource: ExtensionDeviceSource!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = ExtensionDeviceSource(localizedName: CaMirrorShared.deviceName)
        do {
            try provider.addDevice(deviceSource.device)
        } catch {
            fatalError("Failed to add device: \(error.localizedDescription)")
        }
    }

    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let props = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { props.manufacturer = "CaMirror" }
        return props
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}
