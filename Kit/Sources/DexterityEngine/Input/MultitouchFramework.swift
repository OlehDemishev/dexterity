import Foundation
import IOKit
import CMultitouch
import DexterityCore

// The live `MultitouchBackend`: the private MultitouchSupport.framework, loaded with dlopen, and IOKit
// notifications for devices that come and go (#53, ADR-0035).
//
// Required: MTDeviceCreateList, and MTRegisterContactFrameCallback, MTDeviceStart and their opposites (a
// device that cannot be stopped must not be released). Everything else is looked up with dlsym and optional: a symbol missing after a macOS update costs a detail (the kind,
// the size, hot-plug), never the touches.

private typealias MTContactCallback = @convention(c) (
    UnsafeMutableRawPointer?,          // device
    UnsafeMutablePointer<MTFinger>?,   // fingers
    Int32,                             // finger count
    Double,                            // timestamp
    Int32                              // frame number
) -> Int32

private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTRegisterCallbackFn = @convention(c) (UnsafeMutableRawPointer?, MTContactCallback?) -> Void
private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
private typealias MTDeviceFn = @convention(c) (UnsafeMutableRawPointer?) -> Void
private typealias MTDeviceBoolFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
private typealias MTDeviceInt32Fn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<Int32>?) -> Int32
private typealias MTDeviceSizeFn = @convention(c) (
    UnsafeMutableRawPointer?, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?
) -> Int32
private typealias MTDeviceServiceFn = @convention(c) (UnsafeMutableRawPointer?) -> io_service_t

private let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

/// Called by the framework on its own thread, ~100 times a second per device. Cheap: one lookup under a
/// short lock, one array of fingers. `fingers` is invalid after it returns, so they are copied.
private let contactCallback: MTContactCallback = { device, fingers, count, timestamp, _ in
    guard let device, let route = FrameRouter.shared.route(for: device) else { return 0 }
    var touches: [TouchPoint] = []
    if let fingers, count > 0 {
        touches.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let finger = fingers[i]
            touches.append(TouchPoint(
                id: Int(finger.identifier),
                x: Double(finger.normalized.position.x),
                y: Double(finger.normalized.position.y),
                size: Double(finger.size),
                phase: TouchPhase(rawState: Int(finger.state))
            ))
        }
    }
    route.sink(TouchFrame(timestamp: timestamp, touches: touches, device: route.device))
    return 0
}

/// Kept alive while IOKit may call back with it; the notification callback cannot capture context.
private final class WatchBox {
    var changed: (() -> Void)?
    init(_ changed: @escaping () -> Void) { self.changed = changed }
}

private let deviceNotification: IOServiceMatchingCallback = { refcon, iterator in
    // The iterator must be drained, or IOKit sends no further notifications.
    while case let service = IOIteratorNext(iterator), service != 0 {
        IOObjectRelease(service)
    }
    guard let refcon else { return }
    Unmanaged<WatchBox>.fromOpaque(refcon).takeUnretainedValue().changed?()
}

final class MultitouchFramework: MultitouchBackend {
    /// The IORegistry class of every multitouch device: built-in trackpads, Magic Trackpad, Magic Mouse.
    static let serviceClass = "AppleMultitouchDevice"

    private var loaded = false
    private var createList: MTDeviceCreateListFn?
    private var register: MTRegisterCallbackFn?
    private var unregister: MTRegisterCallbackFn?
    private var startDevice: MTDeviceStartFn?
    private var stopDevice: MTDeviceFn?
    private var isBuiltIn: MTDeviceBoolFn?
    private var familyID: MTDeviceInt32Fn?
    private var surfaceSize: MTDeviceSizeFn?
    private var service: MTDeviceServiceFn?

    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var box: Unmanaged<WatchBox>?

    func load() -> Bool {
        if loaded { return true }
        guard let handle = dlopen(frameworkPath, RTLD_NOW) else { return false }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        createList = symbol("MTDeviceCreateList", MTDeviceCreateListFn.self)
        register = symbol("MTRegisterContactFrameCallback", MTRegisterCallbackFn.self)
        startDevice = symbol("MTDeviceStart", MTDeviceStartFn.self)
        unregister = symbol("MTUnregisterContactFrameCallback", MTRegisterCallbackFn.self)
        stopDevice = symbol("MTDeviceStop", MTDeviceFn.self)
        guard createList != nil, register != nil, startDevice != nil, unregister != nil, stopDevice != nil else {
            dexLog("Dexterity: MultitouchSupport functions not found")
            return false
        }
        isBuiltIn = symbol("MTDeviceIsBuiltIn", MTDeviceBoolFn.self)
        familyID = symbol("MTDeviceGetFamilyID", MTDeviceInt32Fn.self)
        surfaceSize = symbol("MTDeviceGetSensorSurfaceDimensions", MTDeviceSizeFn.self)
        service = symbol("MTDeviceGetService", MTDeviceServiceFn.self)
        loaded = true
        return true
    }

    func listDevices() -> [MultitouchDeviceHandle] {
        guard let list = createList?()?.takeRetainedValue() else { return [] }
        var handles: [MultitouchDeviceHandle] = []
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            // One retain for the handle; the list goes away when this function returns.
            let device = Unmanaged<AnyObject>.fromOpaque(raw).retain().toOpaque()
            handles.append(describe(device))
        }
        return handles
    }

    func start(_ device: MultitouchDeviceHandle) {
        register?(device.pointer, contactCallback)
        startDevice?(device.pointer, 0)
    }

    func stop(_ device: MultitouchDeviceHandle) {
        unregister?(device.pointer, contactCallback)
        stopDevice?(device.pointer)
    }

    func release(_ device: MultitouchDeviceHandle) {
        Unmanaged<AnyObject>.fromOpaque(device.pointer).release()
    }

    func watch(_ changed: @escaping () -> Void) -> Bool {
        unwatch()
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return false }
        // Callbacks on main, where the source lives: no lock between them and `stop`.
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let box = Unmanaged.passRetained(WatchBox(changed))
        self.port = port
        self.box = box
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(
                port, type, IOServiceMatching(Self.serviceClass), deviceNotification, box.toOpaque(), &iterator
            )
            guard result == KERN_SUCCESS else {
                unwatch()
                return false
            }
            iterators.append(iterator)
            // Arms the notification; the devices present now are listed by the source itself.
            while case let service = IOIteratorNext(iterator), service != 0 {
                IOObjectRelease(service)
            }
        }
        return true
    }

    func unwatch() {
        if let port { IONotificationPortDestroy(port) }
        port = nil
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let box {
            box.takeUnretainedValue().changed = nil
            // A notification already queued on main runs before this, and finds nothing to call.
            DispatchQueue.main.async { box.release() }
        }
        box = nil
    }

    // MARK: - What a device is

    private func describe(_ device: UnsafeMutableRawPointer) -> MultitouchDeviceHandle {
        var family: Int32 = 0
        let familyKnown = familyID.map { $0(device, &family) == 0 } ?? false
        var width: Int32 = 0, height: Int32 = 0
        let sizeKnown = (surfaceSize.map { $0(device, &width, &height) == 0 } ?? false) && width > 0 && height > 0
        let service = self.service?(device) ?? 0
        let kind = TouchDevice.Kind(
            builtIn: isBuiltIn?(device),
            familyID: familyKnown ? Int(family) : nil,
            driverClass: service == 0 ? nil : Self.parentClass(of: service)
        )
        return MultitouchDeviceHandle(
            pointer: device,
            key: key(of: device, service: service),
            kind: kind,
            // Reported in hundredths of a millimetre (a Magic Trackpad 2: 15600 × 11040).
            width: sizeKnown ? Double(width) / 100 : nil,
            height: sizeKnown ? Double(height) / 100 : nil,
            forceTouch: service == 0 ? nil : Self.forceSupported(service)
        )
    }

    /// The device's own `ForceSupported` property (#56): Yes on a Magic Trackpad 2 (seen on the Mac mini,
    /// macOS 27.3). nil when it is missing, so an unknown device is never taken for one without Force Touch.
    private static func forceSupported(_ service: io_service_t) -> Bool? {
        guard let value = IORegistryEntryCreateCFProperty(service, "ForceSupported" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() else { return nil }
        return (value as? Bool) ?? (value as? NSNumber)?.boolValue
    }

    /// The IORegistry entry id of the device's service: a reconnected device has a new one. Without it
    /// the address, which makes every refresh start the devices over (still correct, only not seamless). Not
    /// MTDeviceGetDeviceID: it may survive a quick reconnect, and the dead handle would be kept.
    private func key(of device: UnsafeMutableRawPointer, service: io_service_t) -> UInt64 {
        var entry: UInt64 = 0
        if service != 0, IORegistryEntryGetRegistryEntryID(service, &entry) == KERN_SUCCESS, entry != 0 {
            return entry
        }
        return UInt64(UInt(bitPattern: device))
    }

    private static func parentClass(of service: io_service_t) -> String? {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        var name = [CChar](repeating: 0, count: 128)
        guard IOObjectGetClass(parent, &name) == KERN_SUCCESS else { return nil }
        return String(cString: name)
    }
}
