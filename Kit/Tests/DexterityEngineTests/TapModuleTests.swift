import XCTest
import DexterityCore
@testable import DexterityEngine

/// Buttons read by the trackpad module (#55): never the real mouse in tests.
final class FakeMouseButtons: MouseButtonsReading {
    let down = Atomic(false)
    let reads = Atomic(0)
    func anyButtonDown() -> Bool {
        reads.set(reads.value + 1)
        return down.value
    }
}

/// The trackpad module with 1-2 finger taps and double taps (#55, ADR-0039): the button state goes into
/// frames, and the timer of a waiting tap runs on the input thread and dies with every way a wait can end.
/// A fake backend and fake buttons: no device is opened, no event is posted.
final class TapModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var scheduler: FakeScheduler!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var buttons: FakeMouseButtons!
    private var input: InputThread!
    private var context: ModuleContext!
    private let fired = Atomic<[Trigger]>([])
    /// What the engine answers when a tap would wait (paused, asleep, another app: no).
    private let mayWait = Atomic(true)
    private var folder: URL!
    /// Short, so the tests that let a wait run out stay fast.
    private let interval = 0.05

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
        let mayWait = self.mayWait
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            mayWaitForDoubleTap: { _ in mayWait.value },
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
        settings.gestures.doubleTapInterval = interval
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

    @discardableResult
    private func send(_ key: UInt64, _ touches: [TouchPoint], at time: Double) -> FrameRouter.Route? {
        guard let pointer = backend.outstanding.first(where: { $0.value == key }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return nil }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
        return route
    }

    private func settle() { input.performSync { } }

    private func timers() -> Int { let module = self.module!; return input.performSync { module.waitingTimerCount } }

    private func fingers(_ count: Int, x: Double = 0.4, y: Double = 0.5) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 0.05, y: y, size: 0.8, phase: .touching) }
    }

    private func tap(_ count: Int, on key: UInt64 = 10, at t: Double) {
        send(key, fingers(count), at: t)
        send(key, fingers(count), at: t + 0.03)
        send(key, [], at: t + 0.06)
    }

    /// Lets the input thread's run loop run the timers that are due.
    private func waitOut() {
        let done = expectation(description: "the wait ran out")
        DispatchQueue.global().asyncAfter(deadline: .now() + interval + GestureArbiter.waitSlack + 0.15) { done.fulfill() }
        wait(for: [done], timeout: 5)
        settle()
    }

    // MARK: - Button state

    func testFramesCarryTheButtonStateOnlyWhileSmallTapsAreArmed() {
        start([.trackpadTap(fingers: 4)])
        tap(4, at: 0)
        settle()
        XCTAssertEqual(buttons.reads.value, 0, "no 1-2 finger tap rule: the buttons are never read")
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 4)])
        rules([.trackpadTap(fingers: 1)])
        tap(1, at: 1)
        settle()
        XCTAssertEqual(buttons.reads.value, 2, "read once per frame with fingers")
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 4), .trackpadTap(fingers: 1)])
    }

    /// The button goes down after the fingers landed, while they press: a click.
    private func click(_ count: Int, at t: Double) {
        buttons.down.set(false)
        send(10, fingers(count), at: t)
        settle()
        buttons.down.set(true)
        send(10, fingers(count), at: t + 0.03)
        settle()
        buttons.down.set(false)
        send(10, [], at: t + 0.06)
    }

    func testAClickIsNoTap() {
        start([.trackpadTap(fingers: 1), .trackpadTap(fingers: 2)])
        click(1, at: 0)
        click(2, at: 1)
        settle()
        XCTAssertEqual(fired.value, [])
        buttons.down.set(false)
        tap(2, at: 2)
        settle()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 2)])
    }

    // MARK: - The wait

    func testTheWaitRunsOutAndTheTapFiresOnce() {
        start([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)])
        tap(2, at: 0)
        settle()
        XCTAssertEqual(fired.value, [], "waiting")
        XCTAssertEqual(timers(), 1)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 2)])
        XCTAssertEqual(timers(), 0)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 2)], "once")
    }

    func testADoubleTapFiresAloneAndEndsTheWait() {
        start([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)])
        tap(2, at: 0)
        tap(2, at: 0.1)
        settle()
        XCTAssertEqual(fired.value, [.trackpadDoubleTap(fingers: 2)])
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadDoubleTap(fingers: 2)], "the timer of the first tap finds nothing")
    }

    func testEveryWayAWaitEndsDropsIt() {
        let ends: [(String, (TapModuleTests) -> Void)] = [
            ("dropWaitingTaps (pause, sleep)", { $0.module.dropWaitingTaps(); $0.settle() }),
            ("rules changed (reload)", { $0.rules([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)]) }),
            ("trigger recording", { $0.module.setTriggerRecording(true); $0.settle(); $0.module.setTriggerRecording(false); $0.settle() }),
            ("device gone", { t in t.backend.present = []; t.backend.notify(); t.scheduler.runPending(); t.settle() }),
            ("module stopped", { $0.module.stop(); $0.settle() }),
        ]
        for (name, end) in ends {
            fired.set([])
            start([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)])
            tap(2, at: 0)
            settle()
            XCTAssertEqual(timers(), 1, name)
            end(self)
            XCTAssertEqual(timers(), 0, name)
            waitOut()
            XCTAssertEqual(fired.value, [], "\(name): the waiting tap never fires")
            module.stop()
            settle()
        }
    }

    /// Review of #55, item 3: while the engine says no (paused, asleep), a tap never waits: it is decided at
    /// the lift, so nothing can fire after the condition ended.
    func testNoTimerWhileTheEngineSaysNo() {
        start([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)])
        mayWait.set(false)
        tap(2, at: 0)
        settle()
        XCTAssertEqual(timers(), 0)
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 2)], "at the lift; the engine refuses it while paused")
        mayWait.set(true)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 2)], "nothing later")
    }

    /// Review of #55, item 4: with the touch visualizer open, a wait that ends with nothing gets a verdict.
    func testAnExpiredWaitTellsTheVisualizer() {
        start([.trackpadDoubleTap(fingers: 2)])
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        tap(2, at: 0)
        settle()
        XCTAssertEqual(timers(), 1)
        waitOut()
        XCTAssertEqual(fired.value, [])
        XCTAssertEqual(feed.updates.value.last?.latest?.verdict, .noSecondTap(.trackpadTap(fingers: 2)))
    }

    func testAnotherDeviceKeepsItsWait() {
        start([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)], devices: [10, 20])
        tap(2, on: 10, at: 0)
        tap(2, on: 20, at: 0.01)
        settle()
        XCTAssertEqual(timers(), 2)
        backend.present = [.init(key: 20)]
        backend.notify()
        scheduler.runPending()
        settle()
        XCTAssertEqual(timers(), 1)
        waitOut()
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 2)], "the device that stayed")
    }
}

/// The engine drops the taps that wait for a second one when Dexterity pauses, the Mac sleeps, the screens
/// sleep or another user takes the screen (#55). Reloads and stopped modules drop them in the module.
final class TapWaitEngineTests: XCTestCase {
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

    private func saveRule(_ trigger: Trigger, onlyIn apps: [String] = []) {
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: Rule(name: "double", trigger: trigger, onlyInApps: apps,
                                                               actions: [.hideFrontApp])), from: .ui), .ok)
    }

    private var context: ModuleContext { h.trackpad.context! }

    /// Review of #55, item 3: no tap begins to wait while paused, asleep, with the screens asleep or another
    /// user in front; the flag is set before the drop is asked for; it ends with the condition.
    func testNoTapWaitsWhilePausedOrAsleep() {
        saveRule(.trackpadDoubleTap(fingers: 2))
        let double = Trigger.trackpadDoubleTap(fingers: 2)
        XCTAssertTrue(context.mayWaitForDoubleTap(double))
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertFalse(context.mayWaitForDoubleTap(double), "paused")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertTrue(context.mayWaitForDoubleTap(double))
        let center = NSWorkspace.shared.notificationCenter
        for (start, end) in [(NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
                             (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
                             (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)] {
            center.post(name: start, object: nil)
            XCTAssertFalse(context.mayWaitForDoubleTap(double), start.rawValue)
            center.post(name: end, object: nil)
            XCTAssertTrue(context.mayWaitForDoubleTap(double), end.rawValue)
        }
        // Two conditions at once: the first to end leaves the other in force.
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertFalse(context.mayWaitForDoubleTap(double), "the screens still sleep")
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertTrue(context.mayWaitForDoubleTap(double))
        XCTAssertEqual(h.trackpad.mayWaitAtDrop, Array(repeating: false, count: h.trackpad.mayWaitAtDrop.count))
        XCTAssertEqual(h.trackpad.mayWaitAtDrop.count, 6, "pause, three conditions, then sleep and screens again")
    }

    /// Review of #55, item 7: a double-tap rule limited to one app makes taps wait only in that app.
    func testATapWaitsOnlyWhereADoubleTapRuleApplies() {
        saveRule(.trackpadDoubleTap(fingers: 2, zone: .upper), onlyIn: ["a.app"])
        h.engine.frontApp.bundleID.set("a.app")
        XCTAssertTrue(context.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2, zone: .topLeft)), "its zone's chain")
        XCTAssertTrue(context.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2, zone: .leftEdgeUpper)))
        XCTAssertFalse(context.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2, zone: .bottomLeft)), "another zone")
        h.engine.frontApp.bundleID.set("b.app")
        XCTAssertFalse(context.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2, zone: .topLeft)), "another app")
        h.engine.frontApp.bundleID.set(nil)
        XCTAssertFalse(context.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2, zone: .topLeft)))
    }

    func testPauseAndSleepDropWaitingTaps() {
        let before = h.trackpad.dropWaitingTapsCount
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.dropWaitingTapsCount, before + 1, "pause")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.dropWaitingTapsCount, before + 1, "resuming drops nothing")
        for (i, name) in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                          NSWorkspace.sessionDidResignActiveNotification].enumerated() {
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            XCTAssertEqual(h.trackpad.dropWaitingTapsCount, before + 2 + i, name.rawValue)
        }
    }
}
