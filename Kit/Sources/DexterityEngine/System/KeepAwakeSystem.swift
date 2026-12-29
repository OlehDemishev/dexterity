import AppKit
import DexterityCore
import IOKit.ps
import IOKit.pwr_mgt

// The system side of the module "Keep Awake" (#172, ADR-0062): power assertions, what is around, and being told when it changes.
// Adapted from AI Hub Bar (AIHubBar/Services/KeepAwake.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// The two power assertions.
enum KeepAwakeAssertion: Hashable {
    /// The Mac does not sleep by itself.
    case system
    /// Its display does not either.
    case display
}

/// What the module can ask to be told about.
enum KeepAwakeEvent: CaseIterable, Hashable {
    case power, displays, apps
    /// A wake from sleep, or a changed system clock.
    case wakeAndClock
}

/// Everything "Keep Awake" uses from the Mac. Main thread. The default (`NoKeepAwakeSystem`) does nothing and reads nothing.
protocol KeepAwakeSystem: AnyObject {
    var now: Date { get }
    var hasBattery: Bool { get }
    func onPower() -> Bool
    func hasExternalDisplay() -> Bool
    func runningApps() -> Set<String>
    /// Takes an assertion; nil: macOS refused.
    func take(_ kind: KeepAwakeAssertion) -> UInt32?
    func release(_ id: UInt32)
    /// Calls `changed` on main whenever it happens; nil stops. At most one observer per event.
    func observe(_ event: KeepAwakeEvent, _ changed: (() -> Void)?)
    /// The one timer: calls `fire` on main at `date`, replacing the one before; nil stops it.
    func setTimer(_ date: Date?, _ fire: @escaping () -> Void)
}

/// Holds nothing, reads nothing, observes nothing. The default outside `EngineDependencies.live`.
final class NoKeepAwakeSystem: KeepAwakeSystem {
    var now: Date { Date() }
    var hasBattery: Bool { true }
    func onPower() -> Bool { false }
    func hasExternalDisplay() -> Bool { false }
    func runningApps() -> Set<String> { [] }
    func take(_ kind: KeepAwakeAssertion) -> UInt32? { nil }
    func release(_ id: UInt32) {}
    func observe(_ event: KeepAwakeEvent, _ changed: (() -> Void)?) {}
    func setTimer(_ date: Date?, _ fire: @escaping () -> Void) {}
}

/// The real Mac. macOS drops the assertions by itself when Dexterity quits or crashes. Nothing polls.
final class MacKeepAwakeSystem: KeepAwakeSystem {
    /// Shown by `pmset -g assertions`, which leaves non-ASCII names empty: a fixed technical name.
    private static let assertionName = "Dexterity keep awake"

    private var powerSource: CFRunLoopSource?
    private var powerChanged: (() -> Void)?
    private var observers: [KeepAwakeEvent: [(NotificationCenter, NSObjectProtocol)]] = [:]
    private var appsObservation: NSKeyValueObservation?
    private var timer: Timer?

    /// The module stops observing before it goes; the power source holds a bare pointer to this object, so never rely on that alone.
    deinit {
        KeepAwakeEvent.allCases.forEach(stop)
        timer?.invalidate()
    }

    var now: Date { Date() }

    var hasBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return list.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }

    /// Unreadable counts as not on power: rather let the Mac sleep.
    func onPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
        return type == kIOPMACPowerKey
    }

    /// A display that is not the Mac's own screen (on a Mac without one, every display counts). Mirrored ones count too.
    func hasExternalDisplay() -> Bool {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    func runningApps() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.compactMap(\.bundleIdentifier))
    }

    func take(_ kind: KeepAwakeAssertion) -> UInt32? {
        let type = kind == .system ? kIOPMAssertPreventUserIdleSystemSleep : kIOPMAssertPreventUserIdleDisplaySleep
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 Self.assertionName as CFString, &id)
        return result == kIOReturnSuccess ? id : nil
    }

    func release(_ id: UInt32) {
        IOPMAssertionRelease(id)
    }

    func observe(_ event: KeepAwakeEvent, _ changed: (() -> Void)?) {
        stop(event)
        guard let changed else { return }
        switch event {
        case .power:
            powerChanged = changed
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard let source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                Unmanaged<MacKeepAwakeSystem>.fromOpaque(context).takeUnretainedValue().powerChanged?()
            }, context)?.takeRetainedValue() else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        case .displays:
            add(event, .default, NSApplication.didChangeScreenParametersNotification, changed)
        case .apps:
            // Not the launch and termination notifications: macOS sends none for menu bar and background apps.
            appsObservation = NSWorkspace.shared.observe(\.runningApplications) { _, _ in
                DispatchQueue.main.async { changed() }
            }
        case .wakeAndClock:
            add(event, NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, changed)
            add(event, .default, .NSSystemClockDidChange, changed)
        }
    }

    private func add(_ event: KeepAwakeEvent, _ center: NotificationCenter, _ name: Notification.Name, _ changed: @escaping () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in changed() }
        observers[event, default: []].append((center, token))
    }

    private func stop(_ event: KeepAwakeEvent) {
        observers.removeValue(forKey: event)?.forEach { $0.0.removeObserver($0.1) }
        switch event {
        case .power:
            if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
            powerSource = nil
            powerChanged = nil
        case .apps:
            appsObservation?.invalidate()
            appsObservation = nil
        case .displays, .wakeAndClock:
            break
        }
    }

    func setTimer(_ date: Date?, _ fire: @escaping () -> Void) {
        timer?.invalidate()
        timer = nil
        guard let date else { return }
        let next = Timer(fire: date, interval: 0, repeats: false) { _ in fire() }
        next.tolerance = 1
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}
