import Foundation
import CoreMediaIO

/// Sends settings to the camera extension by writing its custom CMIO stream property.
enum VirtualCameraLink {
    private static func fourCC(_ s: String) -> UInt32 {
        s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func address(_ selector: UInt32) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func objectIDs(of object: CMIOObjectID, selector: UInt32) -> [CMIOObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }

    private static func name(of object: CMIOObjectID) -> String? {
        var addr = address(UInt32(kCMIOObjectPropertyName))
        var name: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    /// The CaMirror virtual camera's stream, if the extension is installed and running.
    static func findStream() -> CMIOStreamID? {
        let devices = objectIDs(of: CMIOObjectID(kCMIOObjectSystemObject),
                                selector: UInt32(kCMIOHardwarePropertyDevices))
        for device in devices where name(of: device) == CaMirrorShared.deviceName {
            return objectIDs(of: device, selector: UInt32(kCMIODevicePropertyStreams)).first
        }
        return nil
    }

    /// Returns `true` when the extension accepted the settings.
    @discardableResult
    static func send(_ settings: CameraSettings) -> Bool {
        guard let stream = findStream(),
              let data = try? JSONEncoder().encode(settings),
              let json = String(data: data, encoding: .utf8) else { return false }
        var addr = address(fourCC(CaMirrorShared.settingsSelector))
        var settable: DarwinBoolean = false
        guard CMIOObjectIsPropertySettable(stream, &addr, &settable) == noErr, settable.boolValue else { return false }
        var value = json as CFString
        let status = CMIOObjectSetPropertyData(stream, &addr, 0, nil,
                                               UInt32(MemoryLayout<CFString>.size), &value)
        return status == noErr
    }
}
