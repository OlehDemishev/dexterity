import Foundation
import CMultitouch
import DexterityCore

// Raw touches from trackpads and Magic Mouse via the private MultitouchSupport.framework.
// Same approach as BetterTouchTool, MiddleClick and Jitouch. Private API: not allowed in the
// App Store, and an update of macOS may break it. If touches look wrong, check CMultitouch.h first.

private typealias MTContactCallback = @convention(c) (
    UnsafeMutableRawPointer?,          // device
    UnsafeMutablePointer<MTFinger>?,   // fingers
    Int32,                             // finger count
    Double,                            // timestamp
    Int32                              // frame number
) -> Int32

private typealias MTDeviceCreateListFn = @convention(c) () -> UnsafeMutableRawPointer?
private typealias MTRegisterCallbackFn = @convention(c) (UnsafeMutableRawPointer?, MTContactCallback?) -> Void
private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
private typealias MTDeviceStopFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

private let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

/// A C callback cannot capture context, so frames go to the one active source.
private weak var currentSource: MultitouchSource?

/// Called by the framework on its own thread, ~100 times a second per device.
private let contactCallback: MTContactCallback = { _, fingers, count, timestamp, _ in
    var touches: [TouchPoint] = []
    if let fingers, count > 0 {
        touches.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let finger = fingers[i]
            touches.append(TouchPoint(
                id: Int(finger.identifier),
                x: Double(finger.normalized.position.x),
                y: Double(finger.normalized.position.y)
            ))
        }
    }
    // Copied: `fingers` is invalid after the callback returns.
    currentSource?.deliver(TouchFrame(timestamp: timestamp, touches: touches))
    return 0
}

final class MultitouchSource {
    /// Called on the framework's thread. The trackpad module hops to the input thread.
    var onFrame: ((TouchFrame) -> Void)?

    private var handle: UnsafeMutableRawPointer?
    private var deviceList: CFArray?
    private var devices: [UnsafeMutableRawPointer] = []
    private var unregisterFn: MTRegisterCallbackFn?
    private var stopFn: MTDeviceStopFn?

    var deviceCount: Int { devices.count }

    /// Starts reading from every multitouch device. Returns how many were found.
    /// TODO (step 2): hot-plug of Magic Trackpad / Magic Mouse through IOKit notifications.
    @discardableResult
    func start() -> Int {
        stop()
        guard let handle = dlopen(frameworkPath, RTLD_NOW) else {
            dexLog("Dexterity: MultitouchSupport.framework is not available")
            return 0
        }
        self.handle = handle

        guard
            let createList = symbol(handle, "MTDeviceCreateList", as: MTDeviceCreateListFn.self),
            let register = symbol(handle, "MTRegisterContactFrameCallback", as: MTRegisterCallbackFn.self),
            let startDevice = symbol(handle, "MTDeviceStart", as: MTDeviceStartFn.self)
        else {
            dexLog("Dexterity: MultitouchSupport functions not found")
            return 0
        }
        unregisterFn = symbol(handle, "MTUnregisterContactFrameCallback", as: MTRegisterCallbackFn.self)
        stopFn = symbol(handle, "MTDeviceStop", as: MTDeviceStopFn.self)

        guard let raw = createList() else { return 0 }
        let list = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue()
        deviceList = list
        currentSource = self

        for index in 0..<CFArrayGetCount(list) {
            guard let device = CFArrayGetValueAtIndex(list, index) else { continue }
            let pointer = UnsafeMutableRawPointer(mutating: device)
            register(pointer, contactCallback)
            startDevice(pointer, 0)
            devices.append(pointer)
        }
        return devices.count
    }

    func stop() {
        for device in devices {
            unregisterFn?(device, contactCallback)
            stopFn?(device)
        }
        devices.removeAll()
        deviceList = nil
    }

    fileprivate func deliver(_ frame: TouchFrame) {
        onFrame?(frame)
    }

    private func symbol<T>(_ handle: UnsafeMutableRawPointer, _ name: String, as type: T.Type) -> T? {
        guard let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }
}
