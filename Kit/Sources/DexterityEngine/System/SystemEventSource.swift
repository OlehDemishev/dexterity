import AppKit
import CoreLocation
import CoreWLAN
import IOBluetooth
import IOKit
import IOKit.ps
import DexterityCore

/// Tells of apps opening and quitting, the power adapter, waking, times of day, devices, Wi-Fi and the clipboard (ADR-0071).
/// Only what a rule needs is watched.
public protocol SystemEventSource: AnyObject {
    /// Set before `watch`. Called on main. The second value is what the kind needs beside itself (`SystemEventKind`).
    var onEvent: ((SystemEventKind, String?) -> Void)? { get set }
    /// The kinds the rules need, with their values; the whole list each time. Empty stops everything.
    func watch(_ wanted: [SystemEventKind: Set<String>])
}

/// The default: nothing ever happens.
public final class NoSystemEvents: SystemEventSource {
    public var onEvent: ((SystemEventKind, String?) -> Void)?
    public init() {}
    public func watch(_ wanted: [SystemEventKind: Set<String>]) {}
}

public final class LiveSystemEvents: SystemEventSource {
    public var onEvent: ((SystemEventKind, String?) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var powerSource: CFRunLoopSource?
    private var onAdapter: Bool?
    private var times: Set<String> = []
    private var timeTimer: Timer?
    private var clockObservers: [NSObjectProtocol] = []
    private var usb: USBWatcher?
    private var bluetooth: BluetoothWatcher?
    private var wifiTimer: Timer?
    private var network: String?
    private var location: CLLocationManager?
    private var clipboardTimer: Timer?
    private var clipboardCount = 0

    public init() {}

    deinit { watch([:]) }

    public func watch(_ wanted: [SystemEventKind: Set<String>]) {
        let has = { (kinds: SystemEventKind...) in kinds.contains { wanted[$0] != nil } }
        watchWorkspace(has(.appOpened, .appQuit, .wake))
        watchPower(has(.powerConnected, .powerDisconnected))
        watchTimes(wanted[.time] ?? [])
        watchUSB(has(.usbConnected, .usbDisconnected))
        watchBluetooth(has(.bluetoothConnected, .bluetoothDisconnected))
        watchWiFi(has(.wifiJoined, .wifiLeft))
        watchClipboard(has(.clipboardChanged))
    }

    private func watchWorkspace(_ on: Bool) {
        let center = NSWorkspace.shared.notificationCenter
        if !on {
            observers.forEach { center.removeObserver($0) }
            observers = []
            return
        }
        guard observers.isEmpty else { return }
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
    }

    // MARK: Power

    private func watchPower(_ on: Bool) {
        if !on {
            if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
            powerSource = nil
            return
        }
        guard powerSource == nil else { return }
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

    // MARK: Times of day

    private func watchTimes(_ wanted: Set<String>) {
        times = wanted
        if wanted.isEmpty {
            clockObservers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
            clockObservers = []
        } else if clockObservers.isEmpty {
            let again: (Notification) -> Void = { [weak self] _ in self?.scheduleTime() }
            clockObservers = [
                NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: again),
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: again),
                NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: again)
            ]
        }
        scheduleTime()
    }

    private func scheduleTime() {
        timeTimer?.invalidate()
        timeTimer = nil
        let now = Date()
        let next = times.compactMap { text in ScheduledTime(text)?.next(after: now, calendar: .current).map { (at: $0, text: text) } }
            .min { $0.at < $1.at }
        guard let next else { return }
        let timer = Timer(fire: next.at, interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            // Times that fall together all run; one the Mac slept through does not run late.
            if Date().timeIntervalSince(next.at) < 60 { self.onEvent?(.time, next.text) }
            self.scheduleTime()
        }
        RunLoop.main.add(timer, forMode: .common)
        timeTimer = timer
    }

    // MARK: Devices

    private func watchUSB(_ on: Bool) {
        if !on {
            usb = nil
        } else if usb == nil {
            usb = USBWatcher { [weak self] connected, name in self?.onEvent?(connected ? .usbConnected : .usbDisconnected, name) }
        }
    }

    private func watchBluetooth(_ on: Bool) {
        if !on {
            bluetooth?.stop()
            bluetooth = nil
        } else if bluetooth == nil {
            bluetooth = BluetoothWatcher { [weak self] connected, name in
                self?.onEvent?(connected ? .bluetoothConnected : .bluetoothDisconnected, name)
            }
        }
    }

    // MARK: Wi-Fi

    /// macOS gives a network's name only to an app allowed to know the location; asked when the first such rule appears.
    private func watchWiFi(_ on: Bool) {
        if !on {
            wifiTimer?.invalidate()
            wifiTimer = nil
            location = nil
            return
        }
        guard wifiTimer == nil else { return }
        let manager = CLLocationManager()
        location = manager
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        network = CWWiFiClient.shared().interface()?.ssid()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.wifiChanged() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        wifiTimer = timer
    }

    private func wifiChanged() {
        let now = CWWiFiClient.shared().interface()?.ssid()
        guard now != network else { return }
        let before = network
        network = now
        if let before { onEvent?(.wifiLeft, before) }
        if let now { onEvent?(.wifiJoined, now) }
    }

    // MARK: Clipboard

    /// Only the count of changes is read, and the kinds of what is there to leave out what Dexterity pastes itself and
    /// what password managers mark; never the contents.
    private func watchClipboard(_ on: Bool) {
        if !on {
            clipboardTimer?.invalidate()
            clipboardTimer = nil
            return
        }
        guard clipboardTimer == nil else { return }
        clipboardCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, NSPasteboard.general.changeCount != self.clipboardCount else { return }
            self.clipboardCount = NSPasteboard.general.changeCount
            let hidden = ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"]
            if NSPasteboard.general.types?.contains(where: { hidden.contains($0.rawValue) }) == true { return }
            self.onEvent?(.clipboardChanged, nil)
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        clipboardTimer = timer
    }
}

/// USB devices coming and going, by their product name.
private final class USBWatcher {
    private let changed: (Bool, String) -> Void
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var added: io_iterator_t = 0
    private var removed: io_iterator_t = 0

    init(changed: @escaping (Bool, String) -> Void) {
        self.changed = changed
        guard let port else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOUSBHostDevice"), { context, iterator in
            guard let context else { return }
            Unmanaged<USBWatcher>.fromOpaque(context).takeUnretainedValue().read(iterator, connected: true, tell: true)
        }, context, &added)
        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOUSBHostDevice"), { context, iterator in
            guard let context else { return }
            Unmanaged<USBWatcher>.fromOpaque(context).takeUnretainedValue().read(iterator, connected: false, tell: true)
        }, context, &removed)
        // Reading what is there arms the notifications; what was plugged in before is no event.
        read(added, connected: true, tell: false)
        read(removed, connected: false, tell: false)
    }

    deinit {
        if added != 0 { IOObjectRelease(added) }
        if removed != 0 { IOObjectRelease(removed) }
        if let port { IONotificationPortDestroy(port) }
    }

    private func read(_ iterator: io_iterator_t, connected: Bool, tell: Bool) {
        while case let device = IOIteratorNext(iterator), device != 0 {
            let name = IORegistryEntryCreateCFProperty(device, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            IOObjectRelease(device)
            if tell, let name { changed(connected, name.trimmingCharacters(in: .whitespaces)) }
        }
    }
}

/// Bluetooth devices connecting and disconnecting, by their name. macOS asks the user before the first use.
private final class BluetoothWatcher: NSObject {
    private let changed: (Bool, String) -> Void
    private var connect: IOBluetoothUserNotification?
    private var disconnects: [IOBluetoothUserNotification] = []
    /// macOS also reports, as the watch starts, what is connected already.
    private var known: Set<String> = []

    init(changed: @escaping (Bool, String) -> Void) {
        self.changed = changed
        super.init()
        for case let device as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? [] where device.isConnected() {
            known.insert(device.addressString ?? "")
            watchLeaving(device)
        }
        connect = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    func stop() {
        connect?.unregister()
        connect = nil
        disconnects.forEach { $0.unregister() }
        disconnects = []
    }

    private func watchLeaving(_ device: IOBluetoothDevice) {
        if let note = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))) {
            disconnects.append(note)
        }
    }

    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard known.insert(device.addressString ?? "").inserted else { return }
        watchLeaving(device)
        if let name = device.name { changed(true, name) }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        disconnects.removeAll { $0 === note }
        known.remove(device.addressString ?? "")
        if let name = device.name { changed(false, name) }
    }
}
