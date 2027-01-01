import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import DexterityCore

/// Reads and writes the system levels an edge slide follows (#65, ADR-0036, 0038). Called on the levels
/// queue (reads also on main, for Settings), never on the input thread. `live` changes the real Mac; tests
/// pass a fake, so they never change the real volume or brightness or press a real key.
protocol SystemLevelAccess: AnyObject {
    func read(_ level: SystemLevel) -> LevelReading
    /// What the level belongs to now (display, app or output device), cheaply; nil if nothing.
    func target(of level: SystemLevel) -> UInt32?
    /// Sets `value` (0…1) on `target`. `unmute`: also turn mute off (volume only). False if it failed.
    @discardableResult
    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool
    /// Presses the level's keys `presses` times (positive raises, negative lowers) for `target`, read as
    /// `.pressesKeys` (ADR-0038). Asks `stillSliding` before every press and stops at a no, so no key is
    /// pressed after a slide has ended. False if a press failed.
    @discardableResult
    func press(_ level: SystemLevel, presses: Int, target: UInt32, stillSliding: () -> Bool) -> Bool
}

extension SystemLevelAccess {
    func press(_ level: SystemLevel, presses: Int, target: UInt32, stillSliding: () -> Bool) -> Bool { false }
}

/// Never reads or writes anything: every level is unavailable. The default outside `EngineDependencies.live`.
final class NoSystemLevels: SystemLevelAccess {
    func read(_ level: SystemLevel) -> LevelReading {
        .unavailable(level == .brightness ? .noAdjustableDisplay : .noOutput)
    }
    func target(of level: SystemLevel) -> UInt32? { nil }
    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool { false }
}

/// The real levels: brightness through `SystemBrightness`, volume of the default output through CoreAudio.
final class LiveSystemLevels: SystemLevelAccess {
    private let brightness = SystemBrightness(system: .live())
    private let volume = CoreAudioVolume()

    func read(_ level: SystemLevel) -> LevelReading {
        switch level {
        case .brightness: return brightness.read()
        case .volume: return volume.read()
        }
    }

    func target(of level: SystemLevel) -> UInt32? {
        switch level {
        case .brightness: return brightness.target()
        case .volume: return volume.defaultOutput()
        }
    }

    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool {
        switch level {
        case .brightness: return brightness.write(value, target: target)
        case .volume: return volume.write(value, device: target, unmute: unmute)
        }
    }

    func press(_ level: SystemLevel, presses: Int, target: UInt32, stillSliding: () -> Bool) -> Bool {
        level == .brightness && brightness.press(presses, target: target, stillSliding: stillSliding)
    }
}

/// Display brightness for edge slides (ADR-0036, 0038), in this order: the built-in display through
/// DisplayServices; else an awake external display DisplayServices can change; else the brightness keys,
/// if an app that answers them runs (`BrightnessKeyApp.known`); else nothing. The choice is made again on
/// every read and every frame's `target`, so a display or an app that comes or goes is followed.
final class SystemBrightness {
    /// The Mac, as far as brightness needs it. Tests pass fakes, so they never change the real brightness
    /// or press a real key.
    struct System {
        /// The online displays.
        var displays: () -> [DisplayFacts]
        var getBrightness: (UInt32) -> Double?
        var setBrightness: (UInt32, Double) -> Bool
        /// A running app of `BrightnessKeyApp.known`, if any.
        var keyApp: () -> BrightnessKeyApp?
        /// Whether Dexterity may post key presses (Accessibility).
        var mayPressKeys: () -> Bool
        /// Posts one key down and up. False if it could not.
        var pressKey: (BrightnessKey) -> Bool

        static func live() -> System {
            let services = DisplayServicesBrightness()
            let ddc = DDCMonitor()
            func keyApp() -> BrightnessKeyApp? {
                    // Thread-safe (NSRunningApplication returns its properties atomically): read on the levels queue.
                    for known in BrightnessKeyApp.known {
                        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: known.bundleID)
                            .first(where: { !$0.isTerminated }) {
                            return BrightnessKeyApp(name: app.localizedName ?? known.name, processID: app.processIdentifier)
                        }
                    }
                    return nil
            }
            return System(
                displays: {
                    var displays = services.displays()
                    // DDC last (ADR-0076): only where neither macOS nor an app that answers the keys can.
                    let others = displays.filter { !$0.isBuiltIn && !$0.isAsleep && !$0.canChangeBrightness }
                    if !displays.contains(where: { !$0.isAsleep && $0.canChangeBrightness }), keyApp() == nil,
                       let id = ddc.display(among: others.map(\.id)),
                       let index = displays.firstIndex(where: { $0.id == id }) {
                        displays[index].canChangeBrightness = true
                    }
                    return displays
                },
                getBrightness: { services.get($0) ?? ddc.get($0) },
                setBrightness: { services.set($0, $1) || ddc.set($0, $1) },
                keyApp: keyApp,
                mayPressKeys: { Permissions.isAccessibilityTrusted },
                pressKey: { KeySender.press(keyCode: $0.keyCode) }
            )
        }
    }

    private let system: System

    init(system: System) {
        self.system = system
    }

    func way() -> BrightnessWay {
        BrightnessWay.choose(system.displays(), keyApp: system.keyApp())
    }

    func read() -> LevelReading {
        let way = self.way()
        switch way {
        case .macOS(let display):
            guard let value = system.getBrightness(display), value.isFinite else { return .unavailable(.noAdjustableDisplay) }
            return .available(value: min(1, max(0, value)), muted: false, target: display)
        case .keys(let app):
            guard system.mayPressKeys() else { return .unavailable(.needsAccessibilityForKeys) }
            return way.target.map { .pressesKeys(app: app.name, target: $0) } ?? .unavailable(.noAdjustableDisplay)
        case .none:
            return .unavailable(.noAdjustableDisplay)
        }
    }

    func target() -> UInt32? {
        way().target
    }

    func write(_ value: Double, target: UInt32) -> Bool {
        // Only a display macOS can change: the target of the brightness keys has no value to set.
        // The slide has just read `target`; choosing again here would only cost time on every frame.
        guard !BrightnessWay.isApp(target) else { return false }
        return system.setBrightness(target, min(1, max(0, value)))
    }

    func press(_ presses: Int, target: UInt32, stillSliding: () -> Bool) -> Bool {
        let way = self.way()
        guard presses != 0, case .keys = way, way.target == target, system.mayPressKeys() else { return false }
        let key: BrightnessKey = presses > 0 ? .up : .down
        for _ in 0..<abs(presses) {
            guard stillSliding() else { return true }
            guard system.pressKey(key) else { return false }
        }
        return true
    }
}

/// Display brightness through the private DisplayServices framework, opened with `dlopen`. Every symbol is
/// optional: one that is missing after a macOS update makes brightness unavailable, never a crash. Only what
/// macOS itself offers: DDC is `DDCMonitor`.
final class DisplayServicesBrightness {
    private typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let canChange: CanChange?
    private let getter: Get?
    private let setter: Set?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        canChange = symbol("DisplayServicesCanChangeBrightness", as: CanChange.self)
        getter = symbol("DisplayServicesGetBrightness", as: Get.self)
        setter = symbol("DisplayServicesSetBrightness", as: Set.self)
    }

    /// The online displays. Without the symbols nothing can be changed; without `canChange` only the
    /// built-in display is assumed to be (as before ADR-0038), never an external one.
    func displays() -> [DisplayFacts] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        let usable = getter != nil && setter != nil
        return ids.prefix(Int(count)).map { id in
            let builtIn = CGDisplayIsBuiltin(id) != 0
            let changeable = usable && (canChange.map { $0(id) } ?? builtIn)
            return DisplayFacts(id: id, isBuiltIn: builtIn, isAsleep: CGDisplayIsAsleep(id) != 0,
                                canChangeBrightness: changeable)
        }
    }

    func get(_ display: CGDirectDisplayID) -> Double? {
        guard let getter else { return nil }
        var value: Float = 0
        guard getter(display, &value) == 0, value.isFinite else { return nil }
        return Double(value)
    }

    func set(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        guard let setter else { return false }
        return setter(display, Float(min(1, max(0, value)))) == 0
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
