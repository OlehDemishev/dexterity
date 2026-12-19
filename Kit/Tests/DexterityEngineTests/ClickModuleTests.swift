import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// A mouse tap that taps nothing: the test hands it events as the real one would, on the input thread.
final class FakeMouseTap: MouseTapping {
    var onEvent: ((MouseEvent) -> Bool)?
    var onGap: (() -> Void)?
    private(set) var isRunning = false
    /// False: no Accessibility, the tap cannot be made.
    var canStart = true
    private(set) var starts = 0
    private(set) var stops = 0

    func start(on runLoop: CFRunLoop) -> Bool {
        guard canStart else { return false }
        starts += 1
        isRunning = true
        return true
    }

    func stop() {
        if isRunning { stops += 1 }
        isRunning = false
    }

    /// What the real tap does when macOS disables it: tell the module, then switch back on.
    func disabledByMacOS() {
        onGap?()
    }
}

/// A pressure tap that taps nothing. Main thread, like the real one.
final class FakePressureTap: PressureTapping {
    var onStage: ((_ stage: Int, _ age: Double) -> Void)?
    private(set) var isRunning = false
    private(set) var startedOffMain = false

    func start() -> Bool {
        if !Thread.isMainThread { startedOffMain = true }
        isRunning = true
        return true
    }

    func stop() {
        if !Thread.isMainThread { startedOffMain = true }
        isRunning = false
    }
}

/// Buttons the watchdog reads, per button.
final class FakeClickButtons: MouseButtonsReading {
    let held = Atomic<Set<ClickButton>>([])
    func anyButtonDown() -> Bool { !held.value.isEmpty }
    func isDown(_ button: ClickButton) -> Bool { held.value.contains(button) }
}

/// Clicks in the trackpad module (#56, ADR-0040): the tap is there only while a click rule is armed, a click
/// is matched to the fingers of the newest frame, a swallowed down has its up swallowed and a passed one its
/// up passed, across reloads, a stop and Quit; the watchdog closes a press whose up was lost. A fake backend,
/// a fake tap, a fake clock: no device is opened, no event is tapped or posted.
final class ClickModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var tap: FakeMouseTap!
    private var pressureTap: FakePressureTap!
    private var buttons: FakeClickButtons!
    private var input: InputThread!
    private var context: ModuleContext!
    private var folder: URL!
    private let clock = Atomic(100.0)
    private let fired = Atomic<[Trigger]>([])
    /// What `fire` answers (a Force Click rule ran or not).
    private let fireAccepts = Atomic(true)
    /// What the engine decides at a down, and what it was asked.
    private let plan = Atomic<ClickPlan>(.swallowed)
    private let asked = Atomic<[Trigger]>([])
    private let askedWindows = Atomic<[ClickWindows]>([])

    override func setUp() {
        backend = FakeMultitouchBackend()
        router = FrameRouter()
        backend.router = router
        tap = FakeMouseTap()
        pressureTap = FakePressureTap()
        buttons = FakeClickButtons()
        let clock = self.clock
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: FakeScheduler()),
                                buttons: buttons, mouseTap: tap, pressureTap: pressureTap,
                                now: { clock.value })
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fired = self.fired, plan = self.plan, asked = self.asked, accepts = self.fireAccepts
        let askedWindows = self.askedWindows
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return accepts.value },
            clicks: ModuleContext.ClickHandler(down: { trigger, windows, _ in
                asked.set(asked.value + [trigger])
                askedWindows.set(askedWindows.value + [windows])
                return ClickDecision(plan: plan.value, outcome: .unexplained)
            }),
            statusChanged: { }
        )
    }

    override func tearDown() {
        module.stop()
        settle()
        input.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle() { input.performSync { } }

    private func rules(_ triggers: [Trigger]) {
        module.rulesDidChange(RuleIndex(rules: triggers.map { Rule(name: "r", trigger: $0, actions: [.hideFrontApp]) },
                                        excludedApps: []), settings: AppSettings())
        settle()
    }

    private func start(_ triggers: [Trigger]) {
        backend.present = [.init(key: 10)]
        rules(triggers)
        XCTAssertTrue(module.start(context: context))
        settle()
    }

    private var tapRunning: Bool { input.performSync { [tap] in tap!.isRunning } }
    private var held: Int { input.performSync { [module] in module!.heldPresses } }
    private var watchdog: Bool { input.performSync { [module] in module!.clickWatchdogRunning } }

    /// Frames of `count` fingers pressing at (x, y): one now, one 30 ms later (the fake clock moves on), so
    /// the fingers were pressing before a button that goes down next (`ClickOrigin`).
    private func press(_ count: Int, x: Double = 0.5, y: Double = 0.5, phase: TouchPhase? = .touching) {
        frame(count, x: x, y: y, phase: phase)
        clock.set(clock.value + 0.03)
        frame(count, x: x, y: y, phase: phase)
    }

    /// One frame, received now by the fake clock.
    private func frame(_ count: Int, x: Double = 0.5, y: Double = 0.5, phase: TouchPhase? = .touching) {
        guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route") }
        let touches = (0..<count).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 0.01, y: y, size: 0.8, phase: phase) }
        route.sink(TouchFrame(timestamp: clock.value, touches: touches, device: route.device))
        settle()
    }

    private func lift() {
        guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route") }
        route.sink(TouchFrame(timestamp: clock.value, touches: [], device: route.device))
        settle()
    }

    /// The tap's answer to one event: true swallows it.
    @discardableResult
    private func event(_ kind: MouseEvent.Kind, _ button: ClickButton = .left, x: Double = 0, y: Double = 0,
                       synthetic: Bool = false, signals: MouseDownSignals? = .trackpad) -> Bool {
        let tap = self.tap!
        if kind == .down { buttons.held.set(buttons.held.value.union([button])) }
        if kind == .up { buttons.held.set(buttons.held.value.subtracting([button])) }
        return input.performSync {
            tap.onEvent?(MouseEvent(kind: kind, button: button, x: x, y: y, synthetic: synthetic,
                                    signals: kind == .down ? signals : nil)) ?? false
        }
    }

    /// The pressure tap's stage, as it hands it over from main.
    private func stage(_ value: Int, age: Double = 0) {
        let pressureTap = self.pressureTap!
        pressureTap.onStage?(value, age)
        settle()
    }

    /// The watchdog's timer, `count` times.
    private func watchdogTicks(_ count: Int) {
        let module = self.module!
        for _ in 0..<count { input.performSync { module.watchdogFired() } }
    }

    // MARK: - The tap is there only while needed

    func testNoClickRuleNoTap() {
        start([.trackpadTap(fingers: 3)])
        XCTAssertFalse(tapRunning)
        rules([.trackpadClick(fingers: 3)])
        XCTAssertTrue(tapRunning)
        XCTAssertFalse(pressureTap.isRunning, "pressure only for a Force Click rule")
        let starts = tap.starts
        rules([.trackpadClick(fingers: 3), .trackpadForceClick(fingers: 2)])
        XCTAssertTrue(pressureTap.isRunning)
        XCTAssertEqual(tap.starts, starts, "the click tap never restarts for pressure")
        XCTAssertTrue(tapRunning)
        rules([])
        XCTAssertFalse(tapRunning)
        XCTAssertFalse(pressureTap.isRunning)
        XCTAssertFalse(pressureTap.startedOffMain, "the pressure tap lives on main")
    }

    func testThePressureTapDiesWithTheModule() {
        start([.trackpadForceClick(fingers: 1)])
        XCTAssertTrue(pressureTap.isRunning)
        module.stop()
        settle()
        XCTAssertFalse(pressureTap.isRunning)
    }

    func testAStoppedModuleHoldsNoTap() {
        start([.trackpadClick(fingers: 3)])
        XCTAssertTrue(tapRunning)
        module.stop()
        settle()
        XCTAssertFalse(tapRunning)
        XCTAssertTrue(module.start(context: context))
        settle()
        XCTAssertTrue(tapRunning)
    }

    func testWithoutAccessibilityThereIsNoTapAndNothingBreaks() {
        tap.canStart = false
        start([.trackpadClick(fingers: 3)])
        XCTAssertFalse(tapRunning)
        press(3)
        lift()
        XCTAssertEqual(fired.value, [])
    }

    // MARK: - Matching the fingers

    func testAClickWithFreshFingersIsAskedAboutWithItsZone() {
        start([.trackpadClick(fingers: 3, zone: .upper)])
        press(3, y: 0.8)
        XCTAssertTrue(event(.down))
        XCTAssertEqual(asked.value, [.trackpadClick(fingers: 3, zone: .upper)])
        XCTAssertTrue(event(.dragged))
        XCTAssertTrue(event(.up))
        XCTAssertEqual(held, 0)
    }

    /// Palm rejection (ADR-0047) is for gestures: a click sees every contact, the palm too, as before.
    func testAClickStillSeesTheUnfilteredFingersWithPalmRejectionOn() {
        backend.present = [.init(key: 10)]
        var gestures = GestureSettings()
        gestures.palmRejection = .strong
        module.rulesDidChange(RuleIndex(rules: [.trackpadClick(fingers: 3), .trackpadClick(fingers: 4)].map {
            Rule(name: "r", trigger: $0, actions: [.hideFrontApp])
        }, excludedApps: []), settings: AppSettings(gestures: gestures))
        settle()
        XCTAssertTrue(module.start(context: context))
        settle()
        func palmFrame() {
            guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
                  let route = router.route(for: pointer) else { return XCTFail("no route") }
            var touches = (0..<3).map { TouchPoint(id: $0 + 1, x: 0.4 + Double($0) * 0.05, y: 0.5, size: 0.8, phase: .touching) }
            touches.append(TouchPoint(id: 9, x: 0.8, y: 0.2, size: 5, phase: .touching))
            route.sink(TouchFrame(timestamp: clock.value, touches: touches, device: route.device))
            settle()
        }
        palmFrame()
        clock.set(clock.value + 0.03)
        palmFrame()
        XCTAssertTrue(event(.down))
        XCTAssertEqual(asked.value, [.trackpadClick(fingers: 4)], "four contacts pressed: the palm counts for a click")
        event(.up)
        lift()
    }

    func testStaleFramesLetTheClickThroughWithoutAsking() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        clock.set(clock.value + 1)
        XCTAssertFalse(event(.down))
        XCTAssertEqual(asked.value, [], "fingers unknown: the engine is not even asked")
        XCTAssertFalse(event(.up))
    }

    func testFingersWithoutPhasesLetTheClickThrough() {
        start([.trackpadClick(fingers: 3)])
        press(3, phase: nil)
        XCTAssertFalse(event(.down))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(asked.value, [])
    }

    func testNoRuleForTheseFingersLetsTheClickThrough() {
        start([.trackpadClick(fingers: 3)])
        press(2)
        XCTAssertFalse(event(.down))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(asked.value, [])
    }

    func testAClickOfAnotherMouseOrTapToClickIsLeftAlone() {
        start([.trackpadClick(fingers: 1, zone: .topLeftCorner)])
        XCTAssertFalse(event(.down), "no finger on the trackpad")
        XCTAssertFalse(event(.up))
        press(1, phase: .breaking)
        XCTAssertFalse(event(.down), "tap to click: the finger is lifting")
        XCTAssertFalse(event(.up))
        XCTAssertEqual(asked.value, [])
    }

    func testDexteritysOwnEventsAreNeverLookedAt() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down, synthetic: true))
        XCTAssertFalse(event(.up, synthetic: true))
        XCTAssertEqual(asked.value, [])
    }

    // MARK: - Fire at the up

    func testALetThroughClickFiresAtTheUpUnlessItWasADrag() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down, x: 10, y: 10))
        XCTAssertEqual(fired.value, [], "not at the down")
        XCTAssertFalse(event(.up, x: 11, y: 10))
        XCTAssertEqual(fired.value, [.trackpadClick(fingers: 3)])
        XCTAssertFalse(event(.down, x: 10, y: 10))
        XCTAssertFalse(event(.dragged, x: 60, y: 10))
        XCTAssertFalse(event(.up, x: 60, y: 10))
        XCTAssertEqual(fired.value, [.trackpadClick(fingers: 3)], "a drag stays a drag")
    }

    func testAClickIsNoTapForTheSameFingers() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 3), .trackpadTap(fingers: 3)])
        press(3)
        event(.down)
        clock.set(clock.value + 0.05)
        press(3)
        event(.up)
        lift()
        XCTAssertEqual(fired.value, [.trackpadClick(fingers: 3)], "the click rule only, never the tap")
        // The same touch without the click is a tap.
        clock.set(clock.value + 1)
        press(3)
        clock.set(clock.value + 0.05)
        press(3)
        lift()
        XCTAssertEqual(fired.value, [.trackpadClick(fingers: 3), .trackpadTap(fingers: 3)])
    }

    // MARK: - Pairs, across everything

    func testRulesThatChangeBetweenDownAndUpKeepThePair() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        rules([])
        XCTAssertTrue(tapRunning, "the tap stays for the swallowed press's up")
        XCTAssertTrue(event(.up), "its up is swallowed too")
        XCTAssertFalse(tapRunning, "and then it goes")

        plan.set(.pass)
        rules([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down))
        plan.set(.swallowed)
        rules([.trackpadClick(fingers: 3), .trackpadClick(fingers: 4)])
        XCTAssertFalse(event(.up), "a passed down's up goes on, whatever the rules say now")
    }

    func testAModuleStoppedBetweenDownAndUpStillSwallowsTheUp() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        module.stop()
        settle()
        XCTAssertTrue(tapRunning, "drained, not dropped")
        XCTAssertFalse(event(.down, .right), "but no new click is looked at")
        XCTAssertFalse(event(.up, .right))
        XCTAssertTrue(event(.up))
        XCTAssertFalse(tapRunning)
    }

    func testQuitTakesTheTapAwayAtOnce() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        module.stop()
        module.releaseMouseTap()
        XCTAssertFalse(tapRunning)
        XCTAssertEqual(held, 0)
        XCTAssertFalse(watchdog)
    }

    func testTheWatchdogClosesAPressWhoseUpWasLost() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        XCTAssertTrue(watchdog)
        rules([])
        // The tap was off for a moment: the up never came, the button is up now.
        buttons.held.set([])
        watchdogTicks(1)
        XCTAssertEqual(held, 1, "one look that finds the button up is not enough")
        watchdogTicks(1)
        XCTAssertEqual(held, 0)
        XCTAssertFalse(watchdog)
        XCTAssertFalse(tapRunning, "the tap kept for that press goes")
    }

    func testTheWatchdogLeavesAHeldPressAlone() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        watchdogTicks(3)
        XCTAssertEqual(held, 1)
        XCTAssertTrue(event(.up))
        XCTAssertFalse(watchdog)
    }

    func testTheWatchdogTimerRunsByItself() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        buttons.held.set([])
        let done = expectation(description: "watchdog")
        DispatchQueue.global().asyncAfter(deadline: .now() + 2 * ClickSettings().watchdogInterval + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(held, 0)
    }

    // MARK: - Force Click

    func testAForceClickFiresOnceAndThenTheClickDoesNot() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 2), .trackpadForceClick(fingers: 2)])
        press(2)
        XCTAssertFalse(event(.down))
        stage(1)
        stage(2)
        stage(2)
        XCTAssertFalse(event(.up))
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 2)])
    }

    func testAForceClickWithoutARuleLeavesTheClickToFire() {
        plan.set(.passAndFireAtUp)
        fireAccepts.set(false)
        start([.trackpadClick(fingers: 2), .trackpadForceClick(fingers: 2)])
        press(2)
        event(.down)
        stage(2)
        event(.up)
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 2), .trackpadClick(fingers: 2)])
    }

    func testAForceClickRuleAloneLetsTheClickThrough() {
        plan.set(.pass)
        start([.trackpadForceClick(fingers: 1)])
        XCTAssertTrue(pressureTap.isRunning)
        press(1)
        XCTAssertFalse(event(.down))
        stage(2)
        XCTAssertFalse(event(.up))
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 1)])
    }

    func testPressureWithoutAForceClickRuleIsIgnored() {
        plan.set(.pass)
        start([.trackpadClick(fingers: 2)])
        press(2)
        event(.down)
        stage(2)
        event(.up)
        XCTAssertEqual(fired.value, [])
    }

    // MARK: - Review fixes (#56)

    func testAfterMacOSDisabledTheTapNoLaterEventMatchesAnOldPress() {
        // The blocker: a swallowed press whose up was missed must not take the drags and up of a new click
        // whose down was missed too.
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        let tap = self.tap!
        input.performSync { tap.disabledByMacOS() }
        XCTAssertEqual(held, 0, "every press forgotten at once")
        XCTAssertFalse(watchdog)
        XCTAssertTrue(tapRunning, "the tap goes on")
        // The user holds a new click (its down came while the tap was off): its drags and up go on.
        buttons.held.set([.left])
        XCTAssertFalse(event(.dragged, x: 40, y: 40))
        XCTAssertFalse(event(.up, x: 40, y: 40))
        XCTAssertEqual(fired.value, [])
    }

    func testATapThatStopsForgetsItsPresses() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down))
        rules([])
        XCTAssertFalse(tapRunning, "nothing swallowed: the tap goes at once")
        XCTAssertEqual(held, 0, "what it did not see is not matched later")
        plan.set(.swallowed)
        rules([.trackpadClick(fingers: 3)])
        XCTAssertFalse(event(.up), "an up without a known press goes on")
        XCTAssertEqual(fired.value, [])
    }

    func testAClickOfAnotherMouseWhileFingersRestIsLeftAlone() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down, signals: MouseDownSignals(subtype: 0)))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(asked.value, [], "not the trackpad's click: the engine is not asked")
        XCTAssertFalse(event(.down, signals: nil))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(asked.value, [])
        XCTAssertTrue(event(.down), "the trackpad's own click (subtype 3)")
        XCTAssertTrue(event(.up))
    }

    func testBothWindowsOfTheDownReachTheEngine() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        let tap = self.tap!
        buttons.held.set([.left])
        let windows = ClickWindows(underPointer: 99, handling: 77)
        input.performSync {
            _ = tap.onEvent?(MouseEvent(kind: .down, button: .left, x: 0, y: 0, windows: windows, signals: .trackpad))
        }
        XCTAssertEqual(askedWindows.value, [windows])
        event(.up)
    }

    func testABriskClickIsTheTrackpads() {
        // Fingers seen pressing in a single frame, right at the down: a brisk click, still the trackpad's.
        start([.trackpadClick(fingers: 3)])
        frame(3)
        XCTAssertTrue(event(.down))
        XCTAssertTrue(event(.up))
        XCTAssertEqual(asked.value, [.trackpadClick(fingers: 3)])
    }

    func testABriskClickOfAnotherMouseIsNot() {
        start([.trackpadClick(fingers: 3)])
        frame(3)
        XCTAssertFalse(event(.down, signals: MouseDownSignals(subtype: 0)))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(asked.value, [])
    }

    func testASecondDownOnAHeldButtonIsNotAskedAboutAndNothingStaysDown() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down), "the trackpad's click, swallowed")
        XCTAssertFalse(event(.down, signals: MouseDownSignals(subtype: 0)), "another mouse's down on the same button")
        XCTAssertEqual(asked.value, [.trackpadClick(fingers: 3)], "asked once")
        XCTAssertFalse(event(.up), "whichever up comes first goes on")
        XCTAssertFalse(event(.up))
        XCTAssertEqual(held, 0)
        XCTAssertEqual(fired.value, [])
    }

    func testATrackpadClickOnAButtonAnotherMouseHoldsIsNotAskedAbout() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down, signals: MouseDownSignals(subtype: 0)), "another mouse holds the button")
        XCTAssertFalse(event(.down), "the trackpad's click on the same button goes on")
        XCTAssertEqual(asked.value, [], "never decided, so never swallowed")
        XCTAssertFalse(event(.up))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(held, 0)
    }

    func testAStageThatHappenedBeforeTheDownButCameLateFiresNothing() {
        // Main was busy: the stage of an earlier press is handed over after this press went down.
        plan.set(.pass)
        start([.trackpadClick(fingers: 3), .trackpadForceClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down))
        clock.set(clock.value + 0.05)
        stage(2, age: 0.08)
        XCTAssertEqual(fired.value, [], "it happened 30 ms before the down")
        stage(2, age: 0.01)
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 3)])
    }

    func testAStageStampedBeforeTheDownFiresNothing() {
        plan.set(.pass)
        start([.trackpadClick(fingers: 3), .trackpadForceClick(fingers: 3)])
        press(3)
        let down = clock.value
        XCTAssertFalse(event(.down))
        clock.set(down - 0.01)
        stage(2)
        XCTAssertEqual(fired.value, [], "the stage of an earlier press")
        clock.set(down + 0.01)
        stage(2)
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 3)])
    }

    func testADragAwayAndBackFiresNothing() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertFalse(event(.down, x: 10, y: 10))
        XCTAssertFalse(event(.dragged, x: 110, y: 10))
        XCTAssertFalse(event(.dragged, x: 11, y: 10))
        XCTAssertFalse(event(.up, x: 11, y: 10))
        XCTAssertEqual(fired.value, [])
    }

    func testATwoFingerForceClickOnTheRightButtonFires() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 2), .trackpadForceClick(fingers: 2)])
        press(2)
        XCTAssertFalse(event(.down, .right))
        stage(2)
        XCTAssertFalse(event(.up, .right))
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 2)], "the Force Click ran: not also the click")
    }

    func testAStageWithNoPressHeldFiresNothing() {
        start([.trackpadForceClick(fingers: 1)])
        stage(2)
        XCTAssertEqual(fired.value, [])
    }

    func testTheTapsHandlersAreSetOnceAndSurviveAStopAndStart() {
        // Set at init, never written while the input thread could read them.
        XCTAssertNotNil(tap.onEvent)
        XCTAssertNotNil(tap.onGap)
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        module.stop()
        settle()
        XCTAssertTrue(module.start(context: context))
        settle()
        XCTAssertTrue(event(.up), "the swallowed press's up is still swallowed")
    }

    func testAReloadBetweenDownAndUpChangesNeitherSwallowingNorPairing() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        plan.set(.pass)
        rules([.trackpadClick(fingers: 3), .trackpadClick(fingers: 4)])
        XCTAssertTrue(event(.dragged, x: 2, y: 2))
        XCTAssertTrue(event(.up))
        XCTAssertEqual(asked.value.count, 1, "decided once, at the down")
    }
}

/// What the click tap reads from an event. The event is made here and never posted.
final class MouseEventReadingTests: XCTestCase {
    func testADownCarriesBothWindowsAndItsSubtype() throws {
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                          mouseCursorPosition: CGPoint(x: 5, y: 6), mouseButton: .left))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: 99)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: 77)
        event.setIntegerValueField(.mouseEventSubtype, value: 3)
        let mouse = try XCTUnwrap(MouseEventTap.mouseEvent(type: .leftMouseDown, event: event))
        XCTAssertEqual(mouse.windows, ClickWindows(underPointer: 99, handling: 77))
        XCTAssertEqual(mouse.signals, .trackpad)
    }
}

/// The pressure tap's stage bookkeeping, without a tap: no event is tapped or posted.
final class PressureEventTapTests: XCTestCase {
    func testOnlyChangesOfStageGoOnAndAGapForgetsTheLast() {
        let tap = PressureEventTap()
        var stages: [Int] = []
        tap.onStage = { stage, _ in stages.append(stage) }
        tap.receive(stage: 1)
        tap.receive(stage: 2)
        tap.receive(stage: 2)
        XCTAssertEqual(stages, [1, 2])
        // Made, never posted: what macOS sends when it disables a tap.
        let event = CGEvent(source: nil)!
        tap.handle(type: .tapDisabledByTimeout, event: event)
        tap.receive(stage: 2)
        XCTAssertEqual(stages, [1, 2, 2], "the stage after the gap is a change")
        tap.handle(type: .tapDisabledByUserInput, event: event)
        tap.receive(stage: 2)
        XCTAssertEqual(stages, [1, 2, 2, 2])
        tap.stop()
        tap.receive(stage: 2)
        XCTAssertEqual(stages, [1, 2, 2, 2, 2], "a stopped tap forgets its stage")
    }

    func testAStageCarriesItsAgeByTheEventsOwnTime() {
        let tap = PressureEventTap()
        var ages: [Double] = []
        tap.onStage = { _, age in ages.append(age) }
        tap.receive(stage: 2, age: 0.2)
        XCTAssertEqual(ages, [0.2])
        XCTAssertEqual(PressureEventTap.age(eventTimestamp: 100, now: 100.25), 0.25, accuracy: 1e-9)
        XCTAssertEqual(PressureEventTap.age(eventTimestamp: 100, now: 99), 0, "clocks that disagree: no delay")
    }
}

/// Dexterity's own windows and menus, published for the engine.
final class OwnUIMonitorTests: XCTestCase {
    func testOurClickThroughAndHiddenWindowsAreNotOurs() {
        let windows = [
            OwnUIMonitor.OwnWindow(number: 1, visible: true, ignoresMouse: false),   // the Rules window
            OwnUIMonitor.OwnWindow(number: 2, visible: true, ignoresMouse: true),    // the HUD: click-through
            OwnUIMonitor.OwnWindow(number: 3, visible: false, ignoresMouse: false),
            OwnUIMonitor.OwnWindow(number: 4, visible: true, ignoresMouse: false),   // closing
        ]
        XCTAssertEqual(OwnUIMonitor.ownWindows(windows, closing: 4), [1])
    }

    func testPublishesAtTheStartTheMenusAndAnEmptySnapshotAtTheStop() {
        _ = NSApplication.shared
        let monitor = OwnUIMonitor()
        var published: [OwnUISnapshot] = []
        monitor.start { published.append($0) }
        XCTAssertEqual(published.count, 1, "always at the start, even if nothing changed")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSMenu())
        XCTAssertEqual(published.last?.menusOpen, 1, "at once: observed on the posting thread, main")
        monitor.stop()
        XCTAssertEqual(published.last, OwnUISnapshot(), "the engine's copy must not keep a menu open")
        let count = published.count
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: NSMenu())
        XCTAssertEqual(published.count, count, "nothing after the stop")
    }
}
