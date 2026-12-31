import CoreAudio

/// The default input device's mute (roadmap step 6, microphone tools). A device without a mute switch has its input level
/// put to zero instead, and back. Main thread.
enum Microphone {
    /// The level of a device muted by its level, to put back. Forgotten at Quit: the fallback is three quarters.
    private static var levels: [AudioDeviceID: Float32] = [:]

    /// Mutes the microphone in use, or unmutes it. True: it is muted now. Nil: there is none, or it cannot be muted.
    static func toggle() -> Bool? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        if let muted: UInt32 = read(device, kAudioDevicePropertyMute), write(device, kAudioDevicePropertyMute, UInt32(muted == 0 ? 1 : 0)) {
            return muted == 0
        }
        guard let level: Float32 = read(device, kAudioDevicePropertyVolumeScalar) else { return nil }
        let mute = level > 0
        guard write(device, kAudioDevicePropertyVolumeScalar, mute ? Float32(0) : levels[device] ?? 0.75) else { return nil }
        if mute { levels[device] = level }
        return mute
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<Value: Numeric>(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Value? {
        var address = property(selector)
        var value = Value.zero
        var size = UInt32(MemoryLayout<Value>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func write<Value>(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ value: Value) -> Bool {
        var address = property(selector)
        var value = value
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }
}
