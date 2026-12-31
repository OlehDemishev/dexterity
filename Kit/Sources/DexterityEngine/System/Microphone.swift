import AppKit
import CoreAudio
import DexterityCore

/// What the module Microphone needs of the Mac. Nothing is recorded: only the mute switch and one key are looked at.
/// Main thread.
protocol MicrophoneSystem: AnyObject {
    /// Nil: there is no microphone, or it cannot be muted.
    func isMuted() -> Bool?
    func setMuted(_ muted: Bool)
    /// Calls on main when the microphone or its mute changes. Nil: stop.
    func watch(_ changed: (() -> Void)?)
    /// Calls on main when the key goes down and up. `.none`: stop.
    func watch(key: MicrophoneSettings.HoldKey, _ changed: ((Bool) -> Void)?)
}

final class NoMicrophone: MicrophoneSystem {
    func isMuted() -> Bool? { nil }
    func setMuted(_ muted: Bool) {}
    func watch(_ changed: (() -> Void)?) {}
    func watch(key: MicrophoneSettings.HoldKey, _ changed: ((Bool) -> Void)?) {}
}

final class LiveMicrophone: MicrophoneSystem {
    private var listener: AudioObjectPropertyListenerBlock?
    private var watched: AudioDeviceID?
    private var monitors: [Any] = []
    private var timer: Timer?

    func isMuted() -> Bool? { Microphone.isMuted() }
    func setMuted(_ muted: Bool) { _ = Microphone.set(muted: muted) }

    func watch(_ changed: (() -> Void)?) {
        unlisten()
        guard let changed else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.listenToDevice()
            changed()
        }
        self.listener = listener
        var address = Self.defaultInput
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        listenToDevice()
    }

    func watch(key: MicrophoneSettings.HoldKey, _ changed: ((Bool) -> Void)?) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        timer?.invalidate()
        timer = nil
        guard key != .none, let changed else { return }
        var down = false
        let report: (Bool) -> Void = { [weak self] now in
            guard now != down else { return }
            down = now
            self?.timer?.invalidate()
            self?.timer = nil
            changed(now)
            guard now else { return }
            // A release that no monitor saw (secure input, another session) must not leave the microphone on.
            self?.timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
                guard CGEventSource.flagsState(.combinedSessionState).rawValue & key.flag == 0 else { return }
                down = false
                self?.timer?.invalidate()
                self?.timer = nil
                changed(false)
            }
        }
        let handle: (NSEvent) -> Void = { event in
            guard event.keyCode == key.keyCode else { return }
            report(UInt64(event.cgEvent?.flags.rawValue ?? 0) & key.flag != 0)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handle($0); return $0 }) {
            monitors.append(local)
        }
    }

    private static var defaultInput: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static var switches: [AudioObjectPropertyAddress] {
        [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar].map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioDevicePropertyScopeInput,
                                       mElement: kAudioObjectPropertyElementMain)
        }
    }

    private func listenToDevice() {
        guard let listener else { return }
        let device = Microphone.device()
        guard device != watched else { return }
        if let watched {
            for var address in Self.switches { AudioObjectRemovePropertyListenerBlock(watched, &address, .main, listener) }
        }
        watched = device
        if let device {
            for var address in Self.switches { AudioObjectAddPropertyListenerBlock(device, &address, .main, listener) }
        }
    }

    private func unlisten() {
        guard let listener else { return }
        var address = Self.defaultInput
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        if let watched {
            for var address in Self.switches { AudioObjectRemovePropertyListenerBlock(watched, &address, .main, listener) }
        }
        watched = nil
        self.listener = nil
    }
}

/// The default input device's mute (roadmap step 6, microphone tools). A device without a mute switch has its input level
/// put to zero instead, and back. Main thread.
enum Microphone {
    /// The level of a device muted by its level, to put back. Forgotten at Quit: the fallback is three quarters.
    private static var levels: [AudioDeviceID: Float32] = [:]

    /// Mutes the microphone in use, or unmutes it. True: it is muted now. Nil: there is none, or it cannot be muted.
    static func toggle() -> Bool? {
        guard let muted = isMuted(), set(muted: !muted) else { return nil }
        return !muted
    }

    static func device() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    static func isMuted() -> Bool? {
        guard let device = device() else { return nil }
        if isSettable(device, kAudioDevicePropertyMute), let muted: UInt32 = read(device, kAudioDevicePropertyMute) {
            return muted != 0
        }
        guard isSettable(device, kAudioDevicePropertyVolumeScalar),
              let level: Float32 = read(device, kAudioDevicePropertyVolumeScalar) else { return nil }
        return level == 0
    }

    @discardableResult static func set(muted: Bool) -> Bool {
        guard let device = device() else { return false }
        if isSettable(device, kAudioDevicePropertyMute) { return write(device, kAudioDevicePropertyMute, UInt32(muted ? 1 : 0)) }
        guard let level: Float32 = read(device, kAudioDevicePropertyVolumeScalar) else { return false }
        if muted, level > 0 { levels[device] = level }
        if !muted, level > 0 { return true }
        return write(device, kAudioDevicePropertyVolumeScalar, muted ? Float32(0) : levels[device] ?? 0.75)
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func isSettable(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = property(selector)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(device, &address)
            && AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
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
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }
}
