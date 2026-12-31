import AppKit
import IOKit.ps
import DexterityCore

/// Tells of apps opening and quitting, the power adapter and waking (ADR-0070). Watched only while a rule needs it.
public protocol SystemEventSource: AnyObject {
    /// Set before `watch(true)`. Called on main. The second value is the bundle id of the app, where there is one.
    var onEvent: ((SystemEventKind, String?) -> Void)? { get set }
    func watch(_ on: Bool)
}

/// The default: nothing ever happens.
public final class NoSystemEvents: SystemEventSource {
    public var onEvent: ((SystemEventKind, String?) -> Void)?
    public init() {}
    public func watch(_ on: Bool) {}
}

public final class LiveSystemEvents: SystemEventSource {
    public var onEvent: ((SystemEventKind, String?) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var powerSource: CFRunLoopSource?
    private var onAdapter: Bool?

    public init() {}

    deinit { watch(false) }

    public func watch(_ on: Bool) {
        if !on {
            observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
            observers = []
            if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
            powerSource = nil
            return
        }
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        func observe(_ name: Notification.Name, _ handle: @escaping (Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main, using: handle))
        }
        func app(_ note: Notification) -> String? {
            (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        }
        observe(NSWorkspace.didLaunchApplicationNotification) { [weak self] note in
            if let id = app(note) { self?.onEvent?(.appOpened, id) }
        }
        observe(NSWorkspace.didTerminateApplicationNotification) { [weak self] note in
            if let id = app(note) { self?.onEvent?(.appQuit, id) }
        }
        observe(NSWorkspace.didWakeNotification) { [weak self] _ in self?.onEvent?(.wake, nil) }
        onAdapter = Self.isOnAdapter()
        let context = Unmanaged.passUnretained(self).toOpaque()
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<LiveSystemEvents>.fromOpaque(context).takeUnretainedValue().powerChanged()
        }, context)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
    }

    private func powerChanged() {
        let now = Self.isOnAdapter()
        // macOS says this also when only the charge changes.
        guard let now, now != onAdapter else { return }
        let known = onAdapter != nil
        onAdapter = now
        if known { onEvent?(now ? .powerConnected : .powerDisconnected, nil) }
    }

    private static func isOnAdapter() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return nil }
        return type as String == kIOPSACPowerValue
    }
}
