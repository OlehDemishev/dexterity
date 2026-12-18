import XCTest
import DexterityCore
@testable import DexterityEngine

/// The trackpad module with holds and taps beside resting fingers (#57, ADR-0043): the button state goes into
/// frames, and the timer of resting fingers runs on the input thread and dies with every way a rest can end, as
/// the double-tap wait's does (`TapModuleTests`). A fake backend and fake buttons: no device is opened, no
/// event is posted.
final class HoldModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var buttons: FakeMouseButtons!
    private var input: InputThread!
    private var context: ModuleContext!
    private let fired = Atomic<[Trigger]>([])
    private var folder: URL!
    /// Short, so the tests that let a rest run out stay fast.
    private let duration = 0.05

    override func setUp() {
        backend = FakeMultitouchBackend()
        scheduler = FakeScheduler()
        router = FrameRouter()
        backend.router = router
        buttons = FakeMouseButtons()
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: scheduler), buttons: buttons)
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fired = self.fired
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            mayWaitForDoubleTap: { _ in true },
            statusChanged: { }
        )
    }

    override func tearDown() {
        module.stop()
        input.cancel()
        XCTAssertTrue(backend.outstanding.isEmpty)
        try? FileManager.default.removeItem(at: folder)
    }

    private func rules(_ triggers: [Trigger]) {
        var settings = AppSettings()
        settings.gestures.hold.duration = duration
        module.rulesDidChange(RuleIndex(rules: triggers.map { Rule(name: "r", trigger: $0, actions: [.hideFrontApp]) }, excludedApps: []),
                              settings: settings)
        settle()
    }

    private func start(_ triggers: [Trigger], devices keys: [UInt64] = [10]) {
        backend.present = keys.map { .init(key: $0) }
        rules(triggers)
        XCTAssertTrue(module.start(context: context))
        settle()
    }

    private func send(_ key: UInt64, _ touches: [TouchPoint], at time: Double) {
        guard let pointer = backend.outstanding.first(where: { $0.value == key }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
    }

    private func settle() { input.performSync { } }

    private func timers() -> Int { let module = self.module!; return input.performSync { module.holdTimerCount } }

    private func fingers(_ count: Int, x: Double = 0.3) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 0.06, y: 0.5, size: 0.8, phase: .touching) }
    }

    /// Fingers land and rest; no frame comes after the landing, as when they rest perfectly still.
    private func land(_ count: Int, on key: UInt64 = 10, at t: Double = 0) {
        send(key, fingers(count), at: t)
        send(key, fingers(count), at: t + 0.01)
        settle()
    }

    /// Lets the input thread's run loop run the timers that are due.
    private func waitOut() {
        let done = expectation(description: "the rest ran out")
        DispatchQueue.global().asyncAfter(deadline: .now() + duration + 0.15) { done.fulfill() }
        wait(for: [done], timeout: 5)
        settle()
    }

    func testTheButtonsAreReadWhileAHoldOrATapBesideIsArmed() {
        start([.trackpadTap(fingers: 4)])
        land(3)
        send(10, [], at: 0.02)
        settle()
        XCTAssertEqual(buttons.reads.value, 0, "nothing that needs them")
        rules([.trackpadHold(fingers: 3)])
        land(3, at: 1)
        XCTAssertEqual(buttons.reads.value, 2)
        send(10, [], at: 1.02)
        rules([.trackpadTipTap(resting: 1, side: .left)])
        land(1, at: 2)
        XCTAssertEqual(buttons.reads.value, 4)
    }

    func testTheTimerFiresTheHoldOnceWhileTheFingersRest() {
        start([.trackpadHold(fingers: 3), .trackpadTap(fingers: 3)])
        land(3)
        XCTAssertEqual(timers(), 1)
        XCTAssertEqual(fired.value, [])
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadHold(fingers: 3)], "without a frame")
        XCTAssertEqual(timers(), 0)
        send(10, [], at: 2)
        settle()
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadHold(fingers: 3)], "once; the lift is no tap")
    }

    func testFingersThatLiftBeforeTheTimeFireNothing() {
        start([.trackpadHold(fingers: 3)])
        land(3)
        send(10, [], at: 0.02)
        settle()
        waitOut()
        XCTAssertEqual(fired.value, [])
        XCTAssertEqual(timers(), 0, "the timer ran and found nothing")
    }

    func testANewTouchReplacesTheTimer() {
        start([.trackpadHold(fingers: 3), .trackpadHold(fingers: 2)])
        land(3)
        send(10, [], at: 0.02)
        land(2, at: 0.03)
        XCTAssertEqual(timers(), 1, "one per device")
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadHold(fingers: 2)])
    }

    /// Every way the module can stop the rest drops it: the hold never fires afterwards.
    func testEveryWayARestEndsDropsIt() {
        let ends: [(String, (HoldModuleTests) -> Void)] = [
            ("dropWaitingTaps (pause, sleep)", { $0.module.dropWaitingTaps(); $0.settle() }),
            ("rules changed (reload)", { $0.rules([.trackpadHold(fingers: 3)]) }),
            ("trigger recording", { $0.module.setTriggerRecording(true); $0.settle(); $0.module.setTriggerRecording(false); $0.settle() }),
            ("device gone", { t in t.backend.present = []; t.backend.notify(); t.scheduler.runPending(); t.settle() }),
            ("module stopped", { $0.module.stop(); $0.settle() }),
        ]
        for (name, end) in ends {
            fired.set([])
            start([.trackpadHold(fingers: 3)])
            land(3)
            XCTAssertEqual(timers(), 1, name)
            end(self)
            XCTAssertEqual(timers(), 0, name)
            waitOut()
            XCTAssertEqual(fired.value, [], "\(name): the hold never fires")
            module.stop()
            settle()
        }
    }

    /// Pause or sleep while the fingers rest: nothing of that touch fires afterwards, not on a later frame
    /// either, and not a tap beside them.
    func testAfterAPauseTheRestingTouchFiresNothing() {
        start([.trackpadHold(fingers: 2), .trackpadTipTap(resting: 1, side: .right)])
        land(2)
        module.dropWaitingTaps()
        settle()
        send(10, fingers(2), at: 0.5)
        settle()
        waitOut()
        send(10, [], at: 0.6)
        // One finger rests, the pause comes, another taps beside it.
        send(10, fingers(1), at: 1)
        send(10, fingers(1), at: 1.4)
        settle()
        module.dropWaitingTaps()
        settle()
        send(10, fingers(1) + [TouchPoint(id: 9, x: 0.6, y: 0.5, size: 0.8, phase: .touching)], at: 1.5)
        send(10, fingers(1), at: 1.55)
        send(10, [], at: 1.7)
        settle()
        XCTAssertEqual(fired.value, [])
    }

    func testAnotherDeviceKeepsItsRest() {
        start([.trackpadHold(fingers: 3)], devices: [10, 20])
        land(3, on: 10)
        land(3, on: 20)
        XCTAssertEqual(timers(), 2)
        backend.present = [.init(key: 20)]
        backend.notify()
        scheduler.runPending()
        settle()
        XCTAssertEqual(timers(), 1)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadHold(fingers: 3)], "the device that stayed")
    }

    /// With the touch visualizer open, a hold the timer fired gets its verdict, with the resting fingers drawn.
    func testAHoldFiredByTheTimerTellsTheVisualizer() {
        start([.trackpadHold(fingers: 3)])
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        land(3)
        XCTAssertEqual(timers(), 1)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadHold(fingers: 3)])
        let last = feed.updates.value.last
        XCTAssertEqual(last?.latest?.verdict.trigger, .trackpadHold(fingers: 3))
        XCTAssertEqual(last?.frame.touches.count, 3)
    }

    func testATapBesideARestingFingerFires() {
        start([.trackpadTipTap(resting: 1, side: .right)])
        send(10, fingers(1), at: 0)
        send(10, fingers(1), at: 0.4)
        send(10, fingers(1) + [TouchPoint(id: 9, x: 0.6, y: 0.5, size: 0.8, phase: .touching)], at: 0.5)
        send(10, fingers(1), at: 0.58)
        settle()
        XCTAssertEqual(fired.value, [.trackpadTipTap(resting: 1, side: .right)], "at the lift, the resting finger still down")
        send(10, [], at: 0.8)
        settle()
        XCTAssertEqual(fired.value, [.trackpadTipTap(resting: 1, side: .right)])
    }
}

/// The engine and holds (#57): a hold fires from a timer, not from something the user did, so it never runs a
/// rule while the Mac or its screens sleep; Pause and sleep drop resting fingers with the waiting taps.
final class HoldEngineTests: XCTestCase {
    private var h: EngineHarness!

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        h.engine.start()
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    func testAHoldNeverRunsWhileAsleep() {
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: Rule(name: "hold", trigger: .trackpadHold(fingers: 3),
                                                               actions: [.hideFrontApp])), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: Rule(name: "tap", trigger: .trackpadTap(fingers: 3),
                                                               actions: [.hideFrontApp])), from: .ui), .ok)
        let context = h.trackpad.context!
        XCTAssertTrue(context.fire(.trackpadHold(fingers: 3)))
        let center = NSWorkspace.shared.notificationCenter
        for (start, end) in [(NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
                             (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
                             (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)] {
            let drops = h.trackpad.dropWaitingTapsCount
            center.post(name: start, object: nil)
            XCTAssertEqual(h.trackpad.dropWaitingTapsCount, drops + 1, "\(start.rawValue): resting fingers dropped")
            XCTAssertFalse(context.fire(.trackpadHold(fingers: 3)), start.rawValue)
            XCTAssertTrue(context.fire(.trackpadTap(fingers: 3)), "\(start.rawValue): other gestures as before")
            center.post(name: end, object: nil)
            XCTAssertTrue(context.fire(.trackpadHold(fingers: 3)), end.rawValue)
        }
    }
}
