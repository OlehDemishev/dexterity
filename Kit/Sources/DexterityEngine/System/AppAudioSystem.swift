import AppKit
import CoreAudio
import DexterityCore

/// One app's sound taken and played again at another volume or elsewhere. Stopping gives the app its sound back.
protocol AudioTap: AnyObject {
    func setGain(_ gain: Float)
    func stop()
}

/// What "App volume" uses of the Mac. The default (`NoAppAudio`) does nothing: only `EngineDependencies.live` reads audio
/// processes and takes an app's sound. Main thread.
protocol AppAudioSystem: AnyObject {
    var isSupported: Bool { get }
    func apps() -> [AudioApp]
    func outputs() -> [AudioOutput]
    func defaultOutput() -> String?
    /// The first call asks macOS's permission to record system audio. Nil: it could not be done.
    func tap(processes: [UInt32], output: String, gain: Float) -> AudioTap?
    /// Called when apps, what they play or the outputs change; nil stops watching.
    func watch(_ changed: (() -> Void)?)
}

final class NoAppAudio: AppAudioSystem {
    var isSupported: Bool { false }
    func apps() -> [AudioApp] { [] }
    func outputs() -> [AudioOutput] { [] }
    func defaultOutput() -> String? { nil }
    func tap(processes: [UInt32], output: String, gain: Float) -> AudioTap? { nil }
    func watch(_ changed: (() -> Void)?) {}
}

/// Core Audio process taps (macOS 14.2). Written after Apple's "Capturing system audio with Core Audio taps" and
/// AudioCap (insidegui/AudioCap, BSD-2-Clause). No sample is kept, stored or sent: each is scaled and played.
final class LiveAppAudio: AppAudioSystem {
    private var listeners: [(object: AudioObjectID, selector: AudioObjectPropertySelector, block: AudioObjectPropertyListenerBlock)] = []
    private var changed: (() -> Void)?

    var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    func apps() -> [AudioApp] {
        guard #available(macOS 14.2, *) else { return [] }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.bundleIdentifier != nil }
        var found: [String: AudioApp] = [:]
        for process in Self.processes() {
            guard let pid: pid_t = Self.value(process, kAudioProcessPropertyPID, 0), pid != getpid() else { continue }
            let own = Self.string(process, kAudioProcessPropertyBundleID) ?? ""
            // A helper belongs to the app whose identifier begins its own.
            let owner = running.filter { own == $0.bundleIdentifier || own.hasPrefix($0.bundleIdentifier! + ".") }
                .max { $0.bundleIdentifier!.count < $1.bundleIdentifier!.count } ?? running.first { $0.processIdentifier == pid }
            guard let owner, let bundleID = owner.bundleIdentifier else { continue }
            var app = found[bundleID] ?? AudioApp(bundleID: bundleID, name: owner.localizedName ?? bundleID, processes: [], playing: false)
            app.processes.append(process)
            let playing: UInt32 = Self.value(process, kAudioProcessPropertyIsRunningOutput, 0) ?? 0
            app.playing = app.playing || playing != 0
            found[bundleID] = app
        }
        return found.values.map { app in
            var sorted = app
            sorted.processes.sort()
            return sorted
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func outputs() -> [AudioOutput] {
        Self.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).compactMap { device in
            var streams = Self.address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size) == noErr, size > 0,
                  let uid = Self.string(device, kAudioDevicePropertyDeviceUID),
                  let name = Self.string(device, kAudioObjectPropertyName) else { return nil }
            return AudioOutput(uid: uid, name: name)
        }
    }

    func defaultOutput() -> String? {
        guard let device: AudioObjectID = Self.value(AudioObjectID(kAudioObjectSystemObject),
                                                     kAudioHardwarePropertyDefaultOutputDevice, 0), device != 0 else { return nil }
        return Self.string(device, kAudioDevicePropertyDeviceUID)
    }

    func tap(processes: [UInt32], output: String, gain: Float) -> AudioTap? {
        guard #available(macOS 14.2, *) else { return nil }
        return ProcessTap(processes: processes, output: output, gain: gain)
    }

    func watch(_ changed: (() -> Void)?) {
        self.changed = changed
        unlisten()
        guard changed != nil, #available(macOS 14.2, *) else { return }
        listen()
    }

    @available(macOS 14.2, *)
    private func listen() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            add(system, selector) { [weak self] in
                guard let self else { return }
                // The processes are others now: each is listened to anew.
                self.unlisten()
                self.listen()
                self.changed?()
            }
        }
        for process in Self.processes() {
            add(process, kAudioProcessPropertyIsRunningOutput) { [weak self] in self?.changed?() }
        }
    }

    private func add(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ handle: @escaping () -> Void) {
        var address = Self.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in handle() }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return }
        listeners.append((object, selector, block))
    }

    private func unlisten() {
        for listener in listeners {
            var address = Self.address(listener.selector)
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, .main, listener.block)
        }
        listeners = []
    }

    @available(macOS 14.2, *)
    private static func processes() -> [AudioObjectID] {
        list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ empty: T) -> T? {
        var address = address(selector)
        var value = empty
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) { bytes in
            bytes.baseAddress.map { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        }
        return status == noErr ? value : nil
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

/// A private tap that mutes the app only while it is being read, inside a private aggregate device with the output. Both
/// belong to this process: should Dexterity quit or crash, macOS drops them and the app sounds as before.
@available(macOS 14.2, *)
private final class ProcessTap: AudioTap {
    private var tap = AudioObjectID(0), device = AudioObjectID(0)
    private var procedure: AudioDeviceIOProcID?
    /// Read by the audio thread; a float is written and read whole.
    private let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private let queue = DispatchQueue(label: "app.dexterity.app-volume", qos: .userInteractive)

    init?(processes: [UInt32], output: String, gain: Float) {
        self.gain.initialize(to: gain)
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return nil }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Dexterity", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]],
        ]
        let level = self.gain
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr,
              AudioDeviceCreateIOProcIDWithBlock(&procedure, device, queue, { _, input, _, out, _ in
                  Self.play(input, to: out, gain: level.pointee)
              }) == noErr,
              AudioDeviceStart(device, procedure) == noErr else {
            stop()
            return nil
        }
    }

    /// The tap's stereo is the last input stream; it goes to the first two channels of the output, the rest stay silent.
    private static func play(_ input: UnsafePointer<AudioBufferList>, to output: UnsafeMutablePointer<AudioBufferList>, gain: Float) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        guard let source = inputs.last, let from = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0 else { return }
        let sourceChannels = Int(source.mNumberChannels)
        let sourceFrames = Int(source.mDataByteSize) / (MemoryLayout<Float>.size * sourceChannels)
        var channel = 0
        for buffer in outputs {
            let count = Int(buffer.mNumberChannels)
            guard count > 0, let to = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let frames = min(sourceFrames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * count))
            for offset in 0..<count where channel + offset < 2 {
                let pick = min(channel + offset, sourceChannels - 1)
                for frame in 0..<frames { to[frame * count + offset] = from[frame * sourceChannels + pick] * gain }
            }
            channel += count
        }
    }

    func setGain(_ value: Float) { gain.pointee = value }

    func stop() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
            self.procedure = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device) }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        (device, tap) = (0, 0)
    }

    deinit {
        stop()
        // After the device stopped, on the audio queue, so no block still reads it.
        let level = gain
        queue.async { level.deallocate() }
    }
}
