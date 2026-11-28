import Foundation
import CoreAudio

/// Mutes the system default input device through Core Audio.
/// Uses the device's mute property; if the device has none, falls back to setting its
/// input volume to zero (and restores the previous volume when unmuting).
final class MicMuter {
    private(set) var isMuted = false
    private var savedVolumes: [AudioObjectID: [UInt32: Float32]] = [:]
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    init() {
        // Keep the mute applied when the user switches microphones.
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.isMuted else { return }
            _ = self.apply(true)
        }
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, block)
    }

    deinit {
        if isMuted { _ = apply(false) }
        guard let listenerBlock else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, listenerBlock)
    }

    /// Returns `false` if the current microphone can't be muted.
    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        let ok = apply(muted)
        if ok { isMuted = muted }
        return ok
    }

    private func defaultInputDevice() -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private func isSettable(_ device: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> Bool {
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
    }

    private func apply(_ muted: Bool) -> Bool {
        guard let device = defaultInputDevice() else { return false }

        // 1) Hardware/driver mute on the main element or individual channels.
        var mutedAny = false
        for element in [kAudioObjectPropertyElementMain, 1, 2] as [UInt32] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                  mScope: kAudioDevicePropertyScopeInput,
                                                  mElement: element)
            guard isSettable(device, &addr) else { continue }
            var value: UInt32 = muted ? 1 : 0
            if AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr {
                mutedAny = true
            }
        }
        if mutedAny { return true }

        // 2) Fallback: input volume to zero.
        var changedAny = false
        for element in [kAudioObjectPropertyElementMain, 1, 2] as [UInt32] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                  mScope: kAudioDevicePropertyScopeInput,
                                                  mElement: element)
            guard isSettable(device, &addr) else { continue }
            var size = UInt32(MemoryLayout<Float32>.size)
            if muted {
                var current: Float32 = 0
                if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &current) == noErr, current > 0 {
                    savedVolumes[device, default: [:]][element] = current
                }
                var zero: Float32 = 0
                if AudioObjectSetPropertyData(device, &addr, 0, nil, size, &zero) == noErr { changedAny = true }
            } else {
                var restore = savedVolumes[device]?[element] ?? 0.75
                if AudioObjectSetPropertyData(device, &addr, 0, nil, size, &restore) == noErr { changedAny = true }
            }
        }
        if !muted { savedVolumes[device] = nil }
        return changedAny
    }
}
