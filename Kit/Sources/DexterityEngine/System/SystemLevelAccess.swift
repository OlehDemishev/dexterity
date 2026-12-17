import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import DexterityCore

/// Reads and writes the system levels an edge slide follows (#65, ADR-0036). Called on the levels queue
/// (reads also on main, for Settings), never on the input thread. `live` changes the real Mac; tests pass
/// a fake, so they never change the real volume or brightness.
protocol SystemLevelAccess: AnyObject {
    func read(_ level: SystemLevel) -> LevelReading
    /// What the level belongs to now (display or output device), cheaply; nil if nothing.
    func target(of level: SystemLevel) -> UInt32?
    /// Sets `value` (0…1) on `target`. `unmute`: also turn mute off (volume only). False if it failed.
    @discardableResult
    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool
}

/// Never reads or writes anything: every level is unavailable. The default outside `EngineDependencies.live`.
final class NoSystemLevels: SystemLevelAccess {
    func read(_ level: SystemLevel) -> LevelReading {
        .unavailable(level == .brightness ? .noAdjustableDisplay : .noOutput)
    }
    func target(of level: SystemLevel) -> UInt32? { nil }
    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool { false }
}

/// The real levels: brightness of the built-in display through DisplayServices, volume of the default
/// output through CoreAudio.
final class LiveSystemLevels: SystemLevelAccess {
    private let brightness = DisplayServicesBrightness()
    private let volume = CoreAudioVolume()

    func read(_ level: SystemLevel) -> LevelReading {
        switch level {
        case .brightness: return brightness.read()
        case .volume: return volume.read()
        }
    }

    func target(of level: SystemLevel) -> UInt32? {
        switch level {
        case .brightness: return brightness.builtInDisplay()
        case .volume: return volume.defaultOutput()
        }
    }

    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool {
        switch level {
        case .brightness: return brightness.write(value, display: target)
        case .volume: return volume.write(value, device: target, unmute: unmute)
        }
    }
}

/// Brightness of the built-in display, through the private DisplayServices framework, opened with
/// `dlopen`. Every symbol is optional: one that is missing after a macOS update makes brightness
/// unavailable, never a crash. External displays are left alone (DDC is for step 6).
final class DisplayServicesBrightness {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let canChange: CanChange?
    private let get: Get?
    private let set: Set?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        canChange = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)
        get = symbol("DisplayServicesGetBrightness", as: Get.self)
        set = symbol("DisplayServicesSetBrightness", as: Set.self)
    }

    /// The built-in display, if it is on.
    func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }
    }

    func read() -> LevelReading {
        guard let display = builtInDisplay(), let get, set != nil, canChange?(display) ?? true else {
            return .unavailable(.noAdjustableDisplay)
        }
        var value: Float = 0
        guard get(display, &value) == 0, value.isFinite else { return .unavailable(.noAdjustableDisplay) }
        return .available(value: Double(min(1, max(0, value))), muted: false, target: display)
    }

    func write(_ value: Double, display: CGDirectDisplayID) -> Bool {
        guard let set else { return false }
        return set(display, Float(min(1, max(0, value)))) == 0
    }
}

/// Volume of the default output device through CoreAudio. `VirtualMainVolume` is the volume the volume
/// keys change: one value for the whole device, also for devices that only have per-channel volumes
/// (CoreAudio keeps their balance). An output without it (sound over DisplayPort or HDMI to a display)
/// has no volume macOS can change.
final class CoreAudioVolume {
    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static var volumeAddress: AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    }

    func defaultOutput() -> AudioDeviceID? {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    func read() -> LevelReading {
        guard let device = defaultOutput() else { return .unavailable(.noOutput) }
        var address = Self.volumeAddress
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else {
            return .unavailable(.noVolumeControl)
        }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, value.isFinite else {
            return .unavailable(.noVolumeControl)
        }
        return .available(value: Double(min(1, max(0, value))), muted: isMuted(device), target: device)
    }

    private func isMuted(_ device: AudioDeviceID) -> Bool {
        var address = Self.address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr else { return false }
        return muted != 0
    }

    func write(_ value: Double, device: AudioDeviceID, unmute: Bool) -> Bool {
        var address = Self.volumeAddress
        var volume = Float32(min(1, max(0, value)))
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
        if unmute {
            var muteAddress = Self.address(kAudioDevicePropertyMute)
            var off: UInt32 = 0
            if AudioObjectHasProperty(device, &muteAddress) {
                _ = AudioObjectSetPropertyData(device, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &off)
            }
        }
        return status == noErr
    }
}
