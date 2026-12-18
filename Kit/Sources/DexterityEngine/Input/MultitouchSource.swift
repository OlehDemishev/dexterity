import Foundation
import os
import DexterityCore

// Raw touches from trackpads and Magic Mouse via the private MultitouchSupport.framework (see
// MultitouchFramework.swift). Same approach as BetterTouchTool, MiddleClick and Jitouch. Private API: not
// allowed in the App Store, and an update of macOS may break it. If touches look wrong, check CMultitouch.h.
//
// Hot-plug (#53, ADR-0035): the backend tells the source, on the main thread, that a multitouch device
// appeared or went away (IOKit notifications, no polling). The source waits until the burst of
// notifications settles, lists the devices again and compares: new ones are started, gone ones stopped
// and released, the others are left alone, mid-touch or not.

/// A device as the backend lists it.
struct MultitouchDeviceHandle {
    /// The MTDevice, retained once for its holder (`MultitouchBackend.release`). The framework's frame
    /// callback names the device by this address; it is only ever compared, never followed, there.
    let pointer: UnsafeMutableRawPointer
    /// Tells devices apart across two lists: the IORegistry entry id of the device's service, which is
    /// new when the device reconnects. Never logged or recorded.
    let key: UInt64
    let kind: TouchDevice.Kind
    /// Touch surface in millimetres, if reported.
    let width: Double?
    let height: Double?
    /// Force Touch (#56), if reported.
    var forceTouch: Bool? = nil
}

/// What `MultitouchSource` needs from the system. Live: `MultitouchFramework`. Tests: a fake, so they
/// never open a device. Called on the main thread only.
protocol MultitouchBackend: AnyObject {
    /// Loads the framework. false: no multitouch on this Mac (or the private API is gone).
    func load() -> Bool
    /// The devices present now, each retained once for the caller. Every call makes new handles, also
    /// for devices listed before; `key` tells which are the same.
    func listDevices() -> [MultitouchDeviceHandle]
    /// Frames from the device start going to `FrameRouter.shared` (the live backend) or wherever the fake
    /// sends them.
    func start(_ device: MultitouchDeviceHandle)
    /// No more frames from the device. Safe for a device that is already gone.
    func stop(_ device: MultitouchDeviceHandle)
    func release(_ device: MultitouchDeviceHandle)
    /// Calls `changed` on the main thread whenever a multitouch device appears or goes away, until
    /// `unwatch`. false: no notifications (devices are then listed only at start and on wake).
    func watch(_ changed: @escaping () -> Void) -> Bool
    func unwatch()
}

/// Runs the settled refresh after a burst of device notifications. A one-shot, never a repeating timer.
protocol DeviceChangeScheduling {
    /// Runs `work` on the main thread after `delay`, unless the returned cancel is called first.
    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> () -> Void
}

struct MainQueueScheduler: DeviceChangeScheduling {
    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
}

/// Which device address goes to which handler, read by the framework's thread on every frame (~100 times
/// a second per device). One short lock, no allocation, never blocks on anything else (ADR-0006).
///
/// A device leaves the table before it is stopped and released. A callback already past the lookup still
/// delivers its frame, with the device's number; the touch sessions drop frames of devices that are gone.
/// A callback after the lookup finds nothing and drops the frame. Addresses are only compared.
final class FrameRouter: @unchecked Sendable {
    struct Route {
        let device: Int
        let sink: (TouchFrame) -> Void
    }

    /// The one the framework's C callback uses: a C function pointer cannot capture context.
    static let shared = FrameRouter()

    private let routes = OSAllocatedUnfairLock<[UInt: Route]>(initialState: [:])

    func add(_ pointer: UnsafeMutableRawPointer, _ route: Route) {
        let key = UInt(bitPattern: pointer)
        routes.withLock { $0[key] = route }
    }

    func remove(_ pointer: UnsafeMutableRawPointer) {
        let key = UInt(bitPattern: pointer)
        _ = routes.withLock { $0.removeValue(forKey: key) }
    }

    func route(for pointer: UnsafeMutableRawPointer) -> Route? {
        let key = UInt(bitPattern: pointer)
        return routes.withLock { $0[key] }
    }

    var count: Int { routes.withLock { $0.count } }
}

/// The multitouch devices Dexterity reads. Main thread only, except `onFrame`.
final class MultitouchSource {
    /// Called on the framework's thread with each frame. Set before `start`; it is captured then, so a
    /// change takes effect at the next start. The trackpad module hops to the input thread.
    var onFrame: ((TouchFrame) -> Void)?
    /// Called on the main thread with the devices present, whenever they change (also to [] on stop),
    /// before a new device sends its first frame, and after a gone one has left the router but before it is stopped.
    var onDevicesChanged: (([TouchDevice]) -> Void)?

    /// How long a burst of notifications must be quiet before the devices are listed again. A device that
    /// connects is matched in several steps, and a Bluetooth trackpad that is reconnecting can come and go.
    static let settleDelay: TimeInterval = 1.0

    private struct Active {
        let handle: MultitouchDeviceHandle
        let device: TouchDevice
    }

    private let backend: MultitouchBackend
    private let router: FrameRouter
    private let scheduler: DeviceChangeScheduling
    private var active: [Active] = []
    private var running = false
    private var cancelPending: (() -> Void)?
    /// `TouchDevice.id`s are never reused while Dexterity runs.
    private var lastNumber = 0
    private var sink: ((TouchFrame) -> Void)?

    init(
        backend: MultitouchBackend = MultitouchFramework(),
        router: FrameRouter = .shared,
        scheduler: DeviceChangeScheduling = MainQueueScheduler()
    ) {
        self.backend = backend
        self.router = router
        self.scheduler = scheduler
    }

    var devices: [TouchDevice] { active.map(\.device) }
    var deviceCount: Int { active.count }
    /// Whether a refresh is waiting for a burst of notifications to settle.
    var refreshPending: Bool { cancelPending != nil }

    /// Starts reading from every multitouch device and watching for devices that come and go.
    /// Returns how many were found. Stops first if running, so it also serves to start over after sleep.
    @discardableResult
    func start() -> Int {
        stop()
        guard backend.load() else {
            dexLog("Dexterity: MultitouchSupport.framework is not available")
            return 0
        }
        running = true
        sink = onFrame ?? { _ in }
        if !backend.watch({ [weak self] in self?.devicesMayHaveChanged() }) {
            dexLog("Dexterity: multitouch devices are not watched; a device that connects later needs a restart")
        }
        refresh()
        return active.count
    }

    /// Stops every device and the watching. Holds nothing afterwards: no notification port, no pending refresh.
    func stop() {
        guard running else { return }
        running = false
        cancelPending?()
        cancelPending = nil
        backend.unwatch()
        let gone = active
        active = []
        sink = nil
        gone.forEach { router.remove($0.handle.pointer) }
        // The sessions forget the devices before they are stopped, which takes a moment: a frame already
        // past the router meanwhile, say the lift of a tap, queues up behind this and is dropped.
        if !gone.isEmpty { onDevicesChanged?([]) }
        close(gone)
    }

    /// Stops and releases devices that have left the router and that the sessions no longer know.
    private func close(_ gone: [Active]) {
        for entry in gone {
            backend.stop(entry.handle)
            backend.release(entry.handle)
        }
    }

    /// A device notification. Waits for the burst to settle, then lists the devices once.
    func devicesMayHaveChanged() {
        guard running else { return }
        cancelPending?()
        cancelPending = scheduler.schedule(after: Self.settleDelay) { [weak self] in
            self?.cancelPending = nil
            self?.refresh()
        }
    }

    /// Lists the devices and brings the running set in line: starts new ones, stops gone ones.
    func refresh() {
        guard running else { return }
        var listed = Set<UInt64>()
        var fresh: [MultitouchDeviceHandle] = []
        let known = Set(active.map(\.handle.key))
        for handle in backend.listDevices() {
            // The same device twice, or one that is already running: keep the running one.
            if listed.insert(handle.key).inserted, !known.contains(handle.key) {
                fresh.append(handle)
            } else {
                backend.release(handle)
            }
        }
        let gone = active.filter { !listed.contains($0.handle.key) }
        guard !gone.isEmpty || !fresh.isEmpty else { return }

        // Gone: out of the router first, so no new frame is delivered for it; then out of the sessions, so
        // one already on its way is dropped (see `stop`); only then stopped and released.
        gone.forEach { router.remove($0.handle.pointer) }
        let added = fresh.map { handle -> Active in
            lastNumber += 1
            return Active(handle: handle, device: TouchDevice(id: lastNumber, kind: handle.kind,
                                                              width: handle.width, height: handle.height,
                                                              forceTouch: handle.forceTouch))
        }
        active = active.filter { listed.contains($0.handle.key) } + added
        // Sessions learn about new devices before their first frame and drop the gone ones.
        onDevicesChanged?(devices)
        close(gone)
        let sink = self.sink ?? { _ in }
        for entry in added {
            router.add(entry.handle.pointer, FrameRouter.Route(device: entry.device.id, sink: sink))
            backend.start(entry.handle)
        }
        // Kinds only: nothing that identifies the device (ADR-0015).
        let kinds = devices.map(\.kind.rawValue).joined(separator: ", ")
        dexLog("Dexterity: multitouch devices: \(kinds.isEmpty ? "none" : kinds)")
    }
}
