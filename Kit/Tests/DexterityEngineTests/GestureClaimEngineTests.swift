import XCTest
import DexterityCore
@testable import DexterityEngine

/// A gesture whose rule does not apply now takes no touch from another rule (#132, ADR-0053 point 4): the real trackpad
/// module in the engine, with a fake device backend and fake buttons. No device is opened, nothing is posted, the
/// actions are only recorded.
final class GestureClaimEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private var backend: FakeMultitouchBackend!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var clock = 0.0
    private let front = "test.front"
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")

    private let hold = Trigger.trackpadHold(fingers: 3)
    private let swipe3 = Trigger.trackpadSwipe(fingers: 3, direction: .right)
    private let swipe2 = Trigger.trackpadSwipe(fingers: 2, direction: .right)
    private let edge = Trigger.trackpadEdgeSwipe(edge: .left)

    override func setUp() {
        super.setUp()
        backend = FakeMultitouchBackend()
        router = FrameRouter()
        backend.router = router
        backend.present = [.init(key: 10)]
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: FakeScheduler()),
                                buttons: FakeMouseButtons())
        h = EngineHarness(touchModule: module)
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        XCTAssertTrue(backend.outstanding.isEmpty)
        super.tearDown()
    }

    private func start(_ rules: [Rule], excluded: [String] = []) {
        if !excluded.isEmpty {
            var settings = AppSettings()
            settings.excludedApps = excluded
            h.store.save(settings)
        }
        engine.start()
        engine.frontApp.bundleID.set(front)
        for old in engine.ruleFile.rules {
            XCTAssertEqual(engine.execute(.deleteRule(id: old.id), from: .ui), .ok)
        }
        for rule in rules {
            XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        }
        settle()
    }

    private func rule(_ name: String, _ trigger: Trigger, in apps: [String]? = nil, conditions: [RuleCondition] = []) -> Rule {
        Rule(name: name, trigger: trigger, onlyInApps: apps, actions: [.openApp(bundleID: name)], conditions: conditions)
    }

    private let whileNavigating = [RuleCondition(variable: "navigation")]

    private func navigation(_ on: Bool) {
        engine.variables.apply([.setVariable(name: "navigation", value: on ? "on" : "off")])
    }

    private func settle() { engine.inputThread.performSync { } }

    private func send(_ touches: [TouchPoint]) {
        guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route") }
        route.sink(TouchFrame(timestamp: clock, touches: touches, device: route.device))
    }

    private func lift() {
        clock += 0.01
        send([])
        clock += 1
        settle()
    }

    private func points(_ count: Int, x: Double) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 0.04, y: 0.4 + Double($0) * 0.08, size: 0.8, phase: .touching) }
    }

    /// Fingers land at `x`, rest for `rest` seconds of frame time, then move right.
    private func swipe(_ count: Int, from x: Double = 0.3, rest: Double = 0) {
        send(points(count, x: x))
        clock += 0.01
        send(points(count, x: x))
        var rested = 0.0
        while rested < rest {
            clock += 0.1
            rested += 0.1
            send(points(count, x: x))
        }
        for step in 1...10 {
            clock += 0.01
            send(points(count, x: x + Double(step) * 0.03))
        }
        lift()
    }

    private func tap(_ count: Int) {
        send(points(count, x: 0.4))
        clock += 0.05
        send(points(count, x: 0.4))
        clock += 0.01
        send([])
        clock += 0.05
        settle()
    }

    /// What ran since the last call, by the rules' names.
    private func ran(file: StaticString = #filePath, line: UInt = #line) -> [String] {
        settle()
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok, file: file, line: line)
        wait(for: [done], timeout: 10)
        return h.handler.take().compactMap { action in
            if case .openApp(let name) = action, action != sentinel { return name }
            return nil
        }
    }

    // MARK: - The two cases of the issue, with conditions and with app filters

    func testAHoldThatDoesNotApplyLeavesTheRestingSwipeAlone() {
        start([rule("swipe", swipe3), rule("hold", hold, conditions: whileNavigating)])
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), ["swipe"])
        navigation(true)
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), ["hold"], "while it applies the hold claims the resting touch, as before")
        navigation(false)
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), ["swipe"])
    }

    func testAHoldForAnotherAppLeavesTheRestingSwipeAlone() {
        start([rule("swipe", swipe3), rule("hold", hold, in: ["other.app"])])
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), ["swipe"])
        engine.frontApp.bundleID.set("other.app")
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), ["hold"])
    }

    func testAnEdgeSwipeThatDoesNotApplyLeavesTheSwipeAlone() {
        start([rule("swipe", swipe2), rule("edge", edge, conditions: whileNavigating)])
        swipe(2, from: 0.01)
        XCTAssertEqual(ran(), ["swipe"])
        navigation(true)
        swipe(2, from: 0.01)
        XCTAssertEqual(ran(), ["edge"])
    }

    func testAnEdgeSwipeForAnotherAppLeavesTheSwipeAlone() {
        start([rule("swipe", swipe2), rule("edge", edge, in: ["other.app"])])
        swipe(2, from: 0.01)
        XCTAssertEqual(ran(), ["swipe"])
        engine.frontApp.bundleID.set("other.app")
        swipe(2, from: 0.01)
        XCTAssertEqual(ran(), ["edge"])
    }

    func testARuleThatStartsToApplyDuringATouchCountsFromTheNextOne() {
        start([rule("swipe", swipe3), rule("hold", hold, conditions: whileNavigating)])
        send(points(3, x: 0.3))
        clock += 0.01
        send(points(3, x: 0.3))
        settle()
        navigation(true)
        for _ in 0..<8 {
            clock += 0.1
            send(points(3, x: 0.3))
        }
        XCTAssertEqual(ran(), [], "the hold was not armed when this touch began")
        lift()
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), ["hold"])
    }

    // MARK: - Double taps

    func testADoubleTapThatDoesNotApplyMakesNoTapWait() {
        let single = Trigger.trackpadTap(fingers: 3)
        start([rule("single", single), rule("double", .trackpadDoubleTap(fingers: 3), conditions: whileNavigating)])
        tap(3)
        let module = self.module!
        XCTAssertEqual(engine.inputThread.performSync { module.waitingTimerCount }, 0)
        XCTAssertEqual(ran(), ["single"])
        // It stops applying between the two taps: the first fires as the single tap it was, and the second is one too.
        navigation(true)
        clock += 1
        tap(3)
        navigation(false)
        tap(3)
        XCTAssertEqual(ran(), ["single", "single"])
    }

    // MARK: - What still takes every gesture

    func testRecordingATriggerArmsGesturesWhateverTheRulesSay() {
        start([rule("swipe", swipe3, conditions: whileNavigating)], excluded: [front])
        let recorded = expectation(description: "recorded")
        var outcome: TriggerRecordingOutcome?
        engine.onTriggerRecordingFinished = { outcome = $0; recorded.fulfill() }
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        swipe(3)
        wait(for: [recorded], timeout: 5)
        XCTAssertEqual(outcome, .recorded(swipe3))
        XCTAssertEqual(ran(), [])
    }

    func testAnExcludedAppRunsNothing() {
        start([rule("swipe", swipe3), rule("hold", hold)], excluded: [front])
        swipe(3, rest: 0.8)
        XCTAssertEqual(ran(), [])
        engine.frontApp.bundleID.set("other.app")
        swipe(3)
        XCTAssertEqual(ran(), ["swipe"])
    }

    // MARK: - Asked at the start of a touch only

    func testTheRulesAreAskedOncePerTouchAndNeverPerFrame() {
        start([rule("swipe", swipe3), rule("hold", hold, conditions: whileNavigating)])
        let before = engine.touchRulesAsked.value
        swipe(3, rest: 2)
        XCTAssertEqual(engine.touchRulesAsked.value - before, 1, "35 frames, one question")
        swipe(2)
        swipe(3)
        XCTAssertEqual(engine.touchRulesAsked.value - before, 3)
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: .ui), .ok)
        settle()
        swipe(3, rest: 1)
        XCTAssertEqual(engine.touchRulesAsked.value - before, 4, "the same with the visualizer open")
    }

    // MARK: - The Touch Visualizer still says why

    private func verdict(after touch: () -> Void, file: StaticString = #filePath, line: UInt = #line) -> TouchVerdict? {
        var latest: TouchVerdict?
        engine.onTouchVisualizer = { if let verdict = $0.latest?.verdict { latest = verdict } }
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: .ui), .ok, file: file, line: line)
        settle()
        touch()
        settle()
        let drained = expectation(description: "main")
        // The feed delivers at most once per screen refresh.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        return latest
    }

    func testTheVisualizerSaysTheConditionsAreNotMet() {
        start([rule("swipe", swipe3, conditions: whileNavigating)])
        XCTAssertEqual(verdict { swipe(3) }, .handled(swipe3, .conditionsNotMet))
    }

    func testTheVisualizerSaysDexterityIsPausedRatherThanWhatPauseTurnedOff() {
        start([rule("swipe", swipe3, conditions: whileNavigating)])
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(verdict { swipe(3) }, .handled(swipe3, .paused))
    }

    func testTheVisualizerSaysTheRuleIsForOtherApps() {
        start([rule("edge", edge, in: ["other.app"])])
        XCTAssertEqual(verdict { swipe(2, from: 0.01) }, .handled(edge, .onlyInOtherApps))
    }

    func testTheVisualizerSaysTheAppIsExcluded() {
        start([rule("swipe", swipe3)], excluded: [front])
        XCTAssertEqual(verdict { swipe(3) }, .handled(swipe3, .appExcluded))
    }

    func testTheVisualizerShowsTheSwipeThatRanBesideADeadHold() {
        start([rule("swipe", swipe3), rule("hold", hold, conditions: whileNavigating)])
        XCTAssertEqual(verdict { swipe(3, rest: 0.8) }, .handled(swipe3, .ran(rule: "swipe")))
    }
}
