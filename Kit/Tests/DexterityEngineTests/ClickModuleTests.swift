import XCTest
import DexterityCore
@testable import DexterityEngine

/// A mouse tap that taps nothing: the test hands it events as the real one would, on the input thread.
final class FakeMouseTap: MouseTapping {
    var onEvent: ((MouseEvent) -> Bool)?
    private(set) var isRunning = false
    private(set) var watchesPressure = false
    /// False: no Accessibility, the tap cannot be made.
    var canStart = true
    private(set) var starts = 0
    private(set) var stops = 0

    func start(on runLoop: CFRunLoop, pressure: Bool) -> Bool {
        guard canStart else { return false }
        starts += 1
        isRunning = true
        watchesPressure = pressure
        return true
    }

    func stop() {
        if isRunning { stops += 1 }
        isRunning = false
        watchesPressure = false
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

    override func setUp() {
        backend = FakeMultitouchBackend()
        router = FrameRouter()
        backend.router = router
        tap = FakeMouseTap()
        buttons = FakeClickButtons()
        let clock = self.clock
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: FakeScheduler()),
                                buttons: buttons, mouseTap: tap, now: { clock.value })
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fired = self.fired, plan = self.plan, asked = self.asked, accepts = self.fireAccepts
        context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return accepts.value },
            clicks: ModuleContext.ClickHandler(down: { trigger, _, _ in
                asked.set(asked.value + [trigger])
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

    /// A frame of `count` fingers pressing at (x, y), received now by the fake clock.
    private func press(_ count: Int, x: Double = 0.5, y: Double = 0.5, phase: TouchPhase? = .touching) {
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
                       synthetic: Bool = false) -> Bool {
        let tap = self.tap!
        if kind == .down { buttons.held.set(buttons.held.value.union([button])) }
        if kind == .up { buttons.held.set(buttons.held.value.subtracting([button])) }
        return input.performSync {
            tap.onEvent?(MouseEvent(kind: kind, button: button, x: x, y: y, synthetic: synthetic)) ?? false
        }
    }

    // MARK: - The tap is there only while needed

    func testNoClickRuleNoTap() {
        start([.trackpadTap(fingers: 3)])
        XCTAssertFalse(tapRunning)
        rules([.trackpadClick(fingers: 3)])
        XCTAssertTrue(tapRunning)
        XCTAssertFalse(tap.watchesPressure, "pressure only for a Force Click rule")
        rules([.trackpadClick(fingers: 3), .trackpadForceClick(fingers: 2)])
        XCTAssertTrue(tap.watchesPressure)
        rules([])
        XCTAssertFalse(tapRunning)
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
        let module = self.module!
        input.performSync { module.watchdogFired() }
        XCTAssertEqual(held, 0)
        XCTAssertFalse(watchdog)
        XCTAssertFalse(tapRunning, "the tap kept for that press goes")
    }

    func testTheWatchdogLeavesAHeldPressAlone() {
        start([.trackpadClick(fingers: 3)])
        press(3)
        XCTAssertTrue(event(.down))
        let module = self.module!
        input.performSync { module.watchdogFired() }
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
        DispatchQueue.global().asyncAfter(deadline: .now() + ClickSettings().watchdogInterval + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(held, 0)
    }

    // MARK: - Force Click

    func testAForceClickFiresOnceAndThenTheClickDoesNot() {
        plan.set(.passAndFireAtUp)
        start([.trackpadClick(fingers: 2), .trackpadForceClick(fingers: 2)])
        press(2)
        XCTAssertFalse(event(.down))
        XCTAssertFalse(event(.pressure(stage: 1)))
        XCTAssertFalse(event(.pressure(stage: 2)), "a Force Click never swallows anything")
        XCTAssertFalse(event(.pressure(stage: 2)))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 2)])
    }

    func testAForceClickWithoutARuleLeavesTheClickToFire() {
        plan.set(.passAndFireAtUp)
        fireAccepts.set(false)
        start([.trackpadClick(fingers: 2), .trackpadForceClick(fingers: 2)])
        press(2)
        event(.down)
        event(.pressure(stage: 2))
        event(.up)
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 2), .trackpadClick(fingers: 2)])
    }

    func testAForceClickRuleAloneLetsTheClickThrough() {
        plan.set(.pass)
        start([.trackpadForceClick(fingers: 1)])
        XCTAssertTrue(tap.watchesPressure)
        press(1)
        XCTAssertFalse(event(.down))
        XCTAssertFalse(event(.pressure(stage: 2)))
        XCTAssertFalse(event(.up))
        XCTAssertEqual(fired.value, [.trackpadForceClick(fingers: 1)])
    }

    func testPressureWithoutAForceClickRuleIsIgnored() {
        plan.set(.pass)
        start([.trackpadClick(fingers: 2)])
        press(2)
        event(.down)
        XCTAssertFalse(event(.pressure(stage: 2)))
        event(.up)
        XCTAssertEqual(fired.value, [])
    }
}
