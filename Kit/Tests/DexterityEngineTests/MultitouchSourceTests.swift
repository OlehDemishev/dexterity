import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The device list a test controls. Never opens a real device. Counts retains like the real one.
final class FakeMultitouchBackend: MultitouchBackend {
    struct Device {
        let key: UInt64
        var kind: TouchDevice.Kind = .magicTrackpad
    }

    var loads = true
    var watchWorks = true
    /// What `listDevices` returns: the devices present now.
    var present: [Device] = []
    private(set) var listCalls = 0
    private(set) var watching = false
    private(set) var changed: (() -> Void)?
    /// Keys of started, not yet stopped devices, in start order. A key twice = started twice.
    private(set) var started: [UInt64] = []
    private(set) var stopped: [UInt64] = []
    /// Handles given out and not released, by address.
    private(set) var outstanding: [UInt: UInt64] = [:]
    /// Called inside `stop`, to play a frame that arrives while a device is being stopped.
    var duringStop: ((MultitouchDeviceHandle) -> Void)?
    /// What the router held for a device when it was stopped.
    private(set) var routedWhileStopping: [UInt64: Bool] = [:]
    var router: FrameRouter?

    /// Every handle is a fresh allocation, as MTDeviceCreateList makes fresh MTDevice objects.
    func load() -> Bool { loads }

    func listDevices() -> [MultitouchDeviceHandle] {
        listCalls += 1
        return present.map { device in
            let pointer = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
            outstanding[UInt(bitPattern: pointer)] = device.key
            return MultitouchDeviceHandle(pointer: pointer, key: device.key, kind: device.kind, width: 156, height: 110.4)
        }
    }

    func start(_ device: MultitouchDeviceHandle) {
        XCTAssertNotNil(outstanding[UInt(bitPattern: device.pointer)], "started after release")
        started.append(device.key)
    }

    func stop(_ device: MultitouchDeviceHandle) {
        XCTAssertNotNil(outstanding[UInt(bitPattern: device.pointer)], "stopped after release")
        routedWhileStopping[device.key] = router?.route(for: device.pointer) != nil
        duringStop?(device)
        if let index = started.firstIndex(of: device.key) { started.remove(at: index) }
        stopped.append(device.key)
    }

    func release(_ device: MultitouchDeviceHandle) {
        let key = UInt(bitPattern: device.pointer)
        XCTAssertNotNil(outstanding.removeValue(forKey: key), "released twice")
        device.pointer.deallocate()
    }

    func watch(_ changed: @escaping () -> Void) -> Bool {
        guard watchWorks else { return false }
        watching = true
        self.changed = changed
        return true
    }

    func unwatch() {
        watching = false
        changed = nil
    }

    /// IOKit says a device came or went.
    func notify() { changed?() }
}

/// Holds the settle refresh until the test runs it.
final class FakeScheduler: DeviceChangeScheduling {
    final class Item {
        let delay: TimeInterval
        let work: () -> Void
        var cancelled = false
        init(_ delay: TimeInterval, _ work: @escaping () -> Void) { self.delay = delay; self.work = work }
    }

    private(set) var pending: [Item] = []
    private(set) var scheduled = 0

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> () -> Void {
        scheduled += 1
        let item = Item(delay, work)
        pending.append(item)
        return { item.cancelled = true }
    }

    var live: Int { pending.filter { !$0.cancelled }.count }

    /// Runs what is due and not cancelled.
    func runPending() {
        let due = pending.filter { !$0.cancelled }
        pending = []
        due.forEach { $0.work() }
    }
}

final class MultitouchSourceTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var source: MultitouchSource!
    private var published: [[TouchDevice]] = []

    override func setUp() {
        backend = FakeMultitouchBackend()
        scheduler = FakeScheduler()
        router = FrameRouter()
        backend.router = router
        source = MultitouchSource(backend: backend, router: router, scheduler: scheduler)
        source.onDevicesChanged = { [unowned self] in published.append($0) }
        published = []
    }

    override func tearDown() {
        source.stop()
        XCTAssertTrue(backend.outstanding.isEmpty, "every handle is released")
        XCTAssertFalse(backend.watching, "a stopped source watches nothing")
        XCTAssertEqual(router.count, 0, "a stopped source routes nothing")
    }

    func testStartReadsEveryDeviceAndWatches() {
        backend.present = [.init(key: 10), .init(key: 20, kind: .builtInTrackpad)]
        XCTAssertEqual(source.start(), 2)
        XCTAssertEqual(backend.started, [10, 20])
        XCTAssertTrue(backend.watching)
        XCTAssertEqual(router.count, 2)
        XCTAssertEqual(published, [[TouchDevice(id: 1, kind: .magicTrackpad, width: 156, height: 110.4),
                                    TouchDevice(id: 2, kind: .builtInTrackpad, width: 156, height: 110.4)]])
        // Handles of the devices that run are kept; nothing else is.
        XCTAssertEqual(backend.outstanding.count, 2)
    }

    func testNoFrameworkMeansNothing() {
        backend.loads = false
        backend.present = [.init(key: 10)]
        XCTAssertEqual(source.start(), 0)
        XCTAssertFalse(backend.watching)
        XCTAssertEqual(backend.listCalls, 0)
        source.devicesMayHaveChanged()
        XCTAssertEqual(scheduler.scheduled, 0)
    }

    func testWithoutNotificationsDevicesAreStillRead() {
        backend.watchWorks = false
        backend.present = [.init(key: 10)]
        XCTAssertEqual(source.start(), 1)
    }

    func testDeviceThatConnectsIsStartedAndTheOthersAreLeftAlone() {
        backend.present = [.init(key: 10)]
        source.start()
        backend.present = [.init(key: 10), .init(key: 30)]
        backend.notify()
        XCTAssertEqual(source.deviceCount, 1, "nothing happens before the burst settles")
        scheduler.runPending()
        XCTAssertEqual(source.deviceCount, 2)
        XCTAssertEqual(backend.started, [10, 30], "the first device was not started again")
        XCTAssertEqual(backend.stopped, [])
        XCTAssertEqual(published.last?.map(\.id), [1, 2])
        XCTAssertEqual(backend.outstanding.count, 2, "the second list's handle of device 10 was released")
    }

    func testDeviceThatGoesIsStoppedAndReleasedAfterLeavingTheRouter() {
        backend.present = [.init(key: 10), .init(key: 20)]
        source.start()
        backend.present = [.init(key: 20)]
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(backend.stopped, [10])
        XCTAssertEqual(backend.routedWhileStopping[10], false, "no frame of it is delivered once stopping starts")
        XCTAssertEqual(source.deviceCount, 1)
        XCTAssertEqual(published.last?.map(\.id), [2])
        XCTAssertEqual(router.count, 1)
    }

    /// Connect, sleep and reconnect: a new service, so a new key and a new number.
    func testReconnectedDeviceIsANewDevice() {
        backend.present = [.init(key: 10)]
        source.start()
        backend.present = []
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(source.deviceCount, 0)
        XCTAssertEqual(published.last, [])
        backend.present = [.init(key: 11)]
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(source.devices.map(\.id), [2])
        XCTAssertEqual(backend.started, [11])
    }

    /// Gone and back within one burst: the old one is stopped, the new one started, in one refresh.
    func testGoneAndBackWithinOneBurst() {
        backend.present = [.init(key: 10)]
        source.start()
        backend.present = [.init(key: 11)]
        backend.notify(); backend.notify(); backend.notify()
        scheduler.runPending()
        XCTAssertEqual(backend.stopped, [10])
        XCTAssertEqual(backend.started, [11])
        XCTAssertEqual(published.count, 2, "one change for the whole burst")
    }

    func testBurstOfNotificationsListsOnce() {
        backend.present = [.init(key: 10)]
        source.start()
        let before = backend.listCalls
        for _ in 0..<5 { backend.notify() }
        XCTAssertEqual(scheduler.live, 1, "each notification pushes the one refresh back")
        XCTAssertTrue(scheduler.pending.allSatisfy { $0.delay == MultitouchSource.settleDelay })
        scheduler.runPending()
        XCTAssertEqual(backend.listCalls, before + 1)
        XCTAssertFalse(source.refreshPending)
    }

    func testNotificationWithoutChangePublishesNothing() {
        backend.present = [.init(key: 10)]
        source.start()
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(published.count, 1)
        XCTAssertEqual(backend.started, [10])
    }

    func testSameDeviceListedTwiceIsStartedOnce() {
        backend.present = [.init(key: 10), .init(key: 10)]
        XCTAssertEqual(source.start(), 1)
        XCTAssertEqual(backend.started, [10])
        XCTAssertEqual(backend.outstanding.count, 1)
    }

    func testStopReleasesEverythingAndIgnoresLateNotifications() {
        backend.present = [.init(key: 10), .init(key: 20)]
        source.start()
        backend.notify()
        let late = backend.changed
        source.stop()
        XCTAssertEqual(published.last, [])
        XCTAssertEqual(scheduler.live, 0, "the pending refresh is cancelled")
        XCTAssertEqual(Set(backend.stopped), [10, 20])
        XCTAssertEqual(backend.started, [])
        let calls = backend.listCalls
        late?()
        scheduler.runPending()
        source.refresh()
        XCTAssertEqual(backend.listCalls, calls, "a stopped source lists nothing")
        XCTAssertEqual(scheduler.live, 0)
    }

    /// A refresh that was already scheduled when the source stopped does nothing.
    func testRefreshScheduledBeforeStopDoesNothing() {
        backend.present = [.init(key: 10)]
        source.start()
        backend.notify()
        let work = scheduler.pending.last!.work
        source.stop()
        let calls = backend.listCalls
        work()
        XCTAssertEqual(backend.listCalls, calls)
    }

    /// Wake: start over. Every device is stopped, listed again and gets a new number.
    func testStartAgainStartsOver() {
        backend.present = [.init(key: 10)]
        source.start()
        source.start()
        XCTAssertEqual(backend.stopped, [10])
        XCTAssertEqual(backend.started, [10])
        XCTAssertEqual(published.map { $0.map(\.id) }, [[1], [], [2]])
    }

    /// The framework's thread may be inside the callback while `stop` runs. A frame that looks its device up
    /// after it left the router is dropped; one that found its route just before is delivered, with the
    /// device's number, and the touch sessions drop it (TrackpadModuleDeviceTests).
    func testFrameDuringStopFindsNoRoute() {
        var delivered: [TouchFrame] = []
        source.onFrame = { delivered.append($0) }
        backend.present = [.init(key: 10)]
        source.start()
        var probed = false
        backend.duringStop = { [router] handle in
            probed = true
            if let route = router?.route(for: handle.pointer) {
                route.sink(TouchFrame(timestamp: 0, touches: [], device: route.device))
            }
        }
        source.stop()
        XCTAssertTrue(probed)
        XCTAssertEqual(delivered, [])
    }

    /// The real callback runs on another thread while devices come and go on main. The router must hold up.
    func testRouterUnderConcurrentLookups() {
        let router = FrameRouter()
        let pointers = (0..<8).map { _ in UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8) }
        defer { pointers.forEach { $0.deallocate() } }
        let counted = Atomic(0)
        let found = DispatchSemaphore(value: 0)
        let stopFlag = Atomic(false)
        let done = DispatchSemaphore(value: 0)
        let reader = Thread {
            defer { done.signal() }
            while !stopFlag.value {
                for pointer in pointers {
                    if let route = router.route(for: pointer) {
                        route.sink(TouchFrame(timestamp: 0, touches: [], device: route.device))
                    }
                }
            }
        }
        // The reader is running and finds routes before the changes begin.
        router.add(pointers[0], FrameRouter.Route(device: -1, sink: { _ in found.signal() }))
        reader.start()
        XCTAssertEqual(found.wait(timeout: .now() + 10), .success)
        for round in 0..<20_000 {
            let pointer = pointers[round % pointers.count]
            router.add(pointer, FrameRouter.Route(device: round, sink: { _ in counted.set(counted.value + 1) }))
            router.remove(pointers[(round + 3) % pointers.count])
        }
        stopFlag.set(true)
        done.wait()
        pointers.forEach { router.remove($0) }
        XCTAssertEqual(router.count, 0)
        XCTAssertGreaterThan(counted.value, 0, "lookups ran while devices came and went")
    }
}

/// The trackpad module with a fake device list: sessions per device, devices that go mid-touch, the
/// device count, recordings.
final class TrackpadModuleDeviceTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var input: InputThread!
    private var context: ModuleContext!
    private let fired = Atomic<[Trigger]>([])
    private let statusChanges = Atomic(0)
    private var folder: URL!

    override func setUp() {
        backend = FakeMultitouchBackend()
        scheduler = FakeScheduler()
        router = FrameRouter()
        backend.router = router
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: scheduler))
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fired = self.fired
        let statusChanges = self.statusChanges
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            statusChanged: { statusChanges.set(statusChanges.value + 1) }
        )
    }

    override func tearDown() {
        module.stop()
        input.cancel()
        XCTAssertTrue(backend.outstanding.isEmpty)
        try? FileManager.default.removeItem(at: folder)
    }

    private func startModule(devices keys: [UInt64]) {
        backend.present = keys.map { .init(key: $0) }
        // Every trigger a rule could use; one-finger taps and two-finger swipes are not among them.
        module.setTriggerRecording(true)
        XCTAssertTrue(module.start(context: context))
    }

    /// What the framework's callback does: look the device up, deliver with its number.
    @discardableResult
    private func send(_ key: UInt64, _ touches: [TouchPoint], at time: Double) -> FrameRouter.Route? {
        guard let pointer = backend.outstanding.first(where: { $0.value == key }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return nil }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
        return route
    }

    private func settle() {
        input.performSync { }
    }

    private func fingers(_ count: Int, x: Double = 0.3, y: Double = 0.5, firstID: Int = 0) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: firstID + $0, x: x + Double($0) * 0.05, y: y, size: 0.5, phase: .touching) }
    }

    func testTwoDevicesTapAtOnce() {
        startModule(devices: [10, 20])
        send(10, fingers(4), at: 0)
        send(20, fingers(3, firstID: 10), at: 0.001)
        send(10, fingers(4), at: 0.05)
        send(20, fingers(3, firstID: 10), at: 0.051)
        send(10, [], at: 0.1)
        send(20, [], at: 0.101)
        settle()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 4), .trackpadTap(fingers: 3)])
    }

    /// A trackpad goes away with four fingers down. A frame the framework had already looked up arrives
    /// after the device is gone; nothing fires, then or later.
    func testDeviceGoneMidTouchFiresNothing() throws {
        startModule(devices: [10, 20])
        let route = try XCTUnwrap(send(10, fingers(4), at: 0))
        send(10, fingers(4), at: 0.05)
        backend.present = [.init(key: 20)]
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(module.deviceCount, 1)
        // Late frames, already past the router: the lift that would have been a 4-finger tap.
        route.sink(TouchFrame(timestamp: 0.1, touches: [], device: route.device))
        XCTAssertNil(send(10, [], at: 0.11), "a gone device has no route")
        settle()
        XCTAssertEqual(fired.value, [])
        // The device that stayed works as before.
        send(20, fingers(4), at: 0.2)
        send(20, [], at: 0.25)
        settle()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 4)])
    }

    /// The lift passes the router just before its device is taken out and arrives while it is being stopped,
    /// which takes a moment. It must not complete a tap, neither on a disconnect nor on stop.
    func testLiftThatArrivesWhileTheDeviceIsStoppedFiresNothing() throws {
        startModule(devices: [10, 20])
        var stops = 0
        for key in [UInt64(10), 20] {
            let route = try XCTUnwrap(send(key, fingers(4), at: 0))
            send(key, fingers(4), at: 0.05)
            backend.duringStop = { _ in
                stops += 1
                route.sink(TouchFrame(timestamp: 0.1, touches: [], device: route.device))
            }
            if key == 10 {
                backend.present = [.init(key: 20)]
                backend.notify()
                scheduler.runPending()
            } else {
                module.stop()
            }
            settle()
            XCTAssertEqual(fired.value, [])
        }
        XCTAssertEqual(stops, 2)
    }

    /// Stop while fingers are down; a frame that was on its way arrives afterwards and is dropped.
    func testFrameAfterStopFiresNothing() throws {
        startModule(devices: [10])
        let route = try XCTUnwrap(send(10, fingers(4), at: 0))
        module.stop()
        route.sink(TouchFrame(timestamp: 0.1, touches: [], device: route.device))
        settle()
        XCTAssertEqual(fired.value, [])
        XCTAssertEqual(router.count, 0)
    }

    func testDeviceCountFollowsConnectsAndDisconnects() {
        startModule(devices: [10])
        XCTAssertEqual(module.deviceCount, 1)
        let before = statusChanges.value
        backend.present = [.init(key: 10), .init(key: 20)]
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(module.deviceCount, 2)
        XCTAssertGreaterThan(statusChanges.value, before, "the menu is told")
        let afterConnect = statusChanges.value
        backend.present = []
        backend.notify()
        scheduler.runPending()
        XCTAssertEqual(module.deviceCount, 0)
        XCTAssertGreaterThan(statusChanges.value, afterConnect)
    }

    func testDeviceThatConnectsLaterIsArmed() {
        startModule(devices: [])
        backend.present = [.init(key: 30)]
        backend.notify()
        scheduler.runPending()
        send(30, fingers(5), at: 0)
        send(30, [], at: 0.05)
        settle()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 5)])
    }

    func testRecordingWithTwoDevices() throws {
        startModule(devices: [10, 20])
        module.startRecording(label: "two")
        send(10, fingers(2), at: 5)
        send(20, fingers(1, firstID: 7), at: 5.01)
        send(10, [], at: 5.02)
        backend.present = [.init(key: 20)]
        backend.notify()
        scheduler.runPending()
        send(20, [], at: 5.03)
        let recording = try XCTUnwrap(module.stopRecording())
        XCTAssertEqual(recording.frames.map(\.device), [1, 2, 1, 2])
        XCTAssertEqual(recording.frames.map(\.timestamp).first, 0)
        XCTAssertEqual(recording.header.devices?.map(\.id), [1, 2], "a device that left during the recording is still described")
        XCTAssertEqual(recording.frames[0].touches[0].phase, .touching)
        XCTAssertEqual(recording.frames[0].touches[0].size, 0.5)
        // Written and read back: the same, with no serial number, address or name anywhere.
        let text = try recording.encoded()
        XCTAssertEqual(try TouchRecording.decode(text), recording)
        for forbidden in ["serial", "address", "name", "key"] {
            XCTAssertFalse(text.lowercased().contains(forbidden), forbidden)
        }
    }

    func testRestartAfterWakeGivesFreshSessions() {
        startModule(devices: [10])
        send(10, fingers(4), at: 0)
        settle()
        module.restartDevices()
        XCTAssertEqual(module.deviceCount, 1)
        // The same trackpad, under its new number: its lift ends no touch it knows of.
        XCTAssertEqual(send(10, [], at: 0.05)?.device, 2)
        settle()
        XCTAssertEqual(fired.value, [], "the lift after wake ends no tap begun before sleep")
    }
}
