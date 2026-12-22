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

    private let buttons = FakeMouseButtons()
    private let levels = FakeLevels()

    override func setUp() {
        super.setUp()
        build(.magicTrackpad)
    }

    private func build(_ kind: TouchDevice.Kind) {
        backend = FakeMultitouchBackend()
        router = FrameRouter()
        backend.router = router
        backend.present = [.init(key: 10, kind: kind)]
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: FakeScheduler()),
                                buttons: buttons)
        h = EngineHarness(touchModule: module, levels: levels)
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

    // MARK: - The context changes while fingers are down (rule 16)

    /// Command-Tab, a click, a notification: as the engine hears of it.
    private func activate(_ app: String) { engine.frontApp.activated(app) }

    /// The same fingers, still, for `seconds`: a frame every 50 ms.
    private func rest(_ touches: [TouchPoint], _ seconds: Double) {
        var rested = 0.0
        while rested < seconds - 0.001 {
            clock += 0.05
            rested += 0.05
            send(touches)
        }
        settle()
    }

    /// From where `touches` are, all move right; no lift.
    private func move(_ touches: [TouchPoint]) {
        for step in 1...10 {
            clock += 0.01
            send(touches.map { var t = $0; t.x += Double(step) * 0.03; return t })
        }
        settle()
    }

    private func land(_ touches: [TouchPoint]) {
        send(touches)
        clock += 0.01
        send(touches)
        settle()
    }

    func testAFingerRestingWhileAnotherAppComesToTheFrontDoesNotKeepTheOldRules() {
        for kind in [TouchDevice.Kind.magicMouse, .magicTrackpad] {
            h.tearDown()
            build(kind)
            start([rule("swipe", swipe2, in: ["other.app"])])
            land(points(1, x: 0.3))
            rest(points(1, x: 0.3), 5)
            activate("other.app")
            rest(points(1, x: 0.3), 0.2)
            land(points(2, x: 0.3))
            move(points(2, x: 0.3))
            lift()
            XCTAssertEqual(ran(), ["swipe"], "\(kind)")
        }
    }

    func testTheClickThatBringsTheAppToTheFrontLeavesTheNextSwipeToIt() {
        start([rule("swipe", swipe2, in: ["other.app"]), rule("edge", edge, conditions: whileNavigating)])
        land(points(1, x: 0.3))
        buttons.down.set(true)
        rest(points(1, x: 0.3), 0.1)
        activate("other.app")
        rest(points(1, x: 0.3), 0.05)
        buttons.down.set(false)
        rest(points(1, x: 0.3), 0.3)
        land(points(2, x: 0.3))
        move(points(2, x: 0.3))
        lift()
        XCTAssertEqual(ran(), ["swipe"])
    }

    func testAVariableTurnedOnAndOffAgainUnderRestingFingers() {
        start([rule("swipe", swipe3, conditions: whileNavigating)])
        for (switches, wanted) in [([true], ["swipe"]), ([true, false], []), ([true, false, true], ["swipe"])] {
            navigation(false)
            land(points(3, x: 0.3))
            rest(points(3, x: 0.3), 0.3)
            for on in switches {
                navigation(on)
                rest(points(3, x: 0.3), 0.1)
            }
            move(points(3, x: 0.3))
            lift()
            XCTAssertEqual(ran(), wanted, "\(switches)")
        }
    }

    /// The touch lands a moment before the activation is heard of: it is read as if the rules had been there.
    func testATapThatLandsJustBeforeTheActivationNotificationRuns() {
        start([rule("tap", .trackpadTap(fingers: 3), in: ["other.app"]), rule("double", .trackpadDoubleTap(fingers: 4), in: ["other.app"])])
        land(points(3, x: 0.4))
        clock += 0.02
        activate("other.app")
        send(points(3, x: 0.4))
        clock += 0.02
        send([])
        settle()
        XCTAssertEqual(ran(), ["tap"])
    }

    func testAHoldThatLandsJustBeforeTheActivationNotificationRunsOnce() {
        start([rule("hold", hold, in: ["other.app"])])
        land(points(3, x: 0.3))
        rest(points(3, x: 0.3), 0.1)
        activate("other.app")
        rest(points(3, x: 0.3), 0.8)
        lift()
        XCTAssertEqual(ran(), ["hold"])
    }

    /// Fingers that have rested become neither a tap nor a hold because another set of rules came to them.
    func testRestingFingersNeverBecomeATapOrAHold() {
        start([rule("tap", .trackpadTap(fingers: 3), in: ["other.app"]), rule("hold", hold, in: ["other.app"]),
               rule("double", .trackpadDoubleTap(fingers: 3), in: ["other.app"]), rule("swipe", swipe3)])
        land(points(3, x: 0.3))
        rest(points(3, x: 0.3), 5)
        activate("other.app")
        rest(points(3, x: 0.3), 0.05)
        lift()
        XCTAssertEqual(ran(), [], "no tap")
        activate(front)
        land(points(3, x: 0.3))
        rest(points(3, x: 0.3), 5)
        activate("other.app")
        rest(points(3, x: 0.3), 1.5)
        lift()
        XCTAssertEqual(ran(), [], "no hold")
    }

    func testAHoldArmedBeforeAndAfterGoesOnFromItsRealRest() {
        start([rule("hold", hold), rule("swipe", swipe2, in: ["other.app"])])
        // After the replay window: the recognizer takes over what the one before saw, its timer too.
        land(points(3, x: 0.3))
        rest(points(3, x: 0.3), 0.5)
        activate("other.app")
        rest(points(3, x: 0.3), 0.15)
        XCTAssertEqual(ran(), ["hold"], "0.66 s after the fingers landed, not 0.6 s after the change")
        rest(points(3, x: 0.3), 1)
        activate(front)
        rest(points(3, x: 0.3), 1)
        XCTAssertEqual(ran(), [], "a decided touch is not reopened")
        lift()
    }

    func testATapBesideRestingFingers() {
        let tipTap = Trigger.trackpadTipTap(resting: 1, side: .right)
        start([rule("tip", tipTap, in: ["other.app"])])
        func tapBeside() {
            let tapper = TouchPoint(id: 2, x: 0.45, y: 0.4, size: 0.8, phase: .touching)
            land(points(1, x: 0.3) + [tapper])
            rest(points(1, x: 0.3) + [tapper], 0.05)
            clock += 0.01
            send(points(1, x: 0.3))
            settle()
        }
        land(points(1, x: 0.3))
        rest(points(1, x: 0.3), 2)
        activate("other.app")
        rest(points(1, x: 0.3), 0.05)
        tapBeside()
        XCTAssertEqual(ran(), [], "the finger rests from the change")
        lift()
        activate(front)
        land(points(1, x: 0.3))
        rest(points(1, x: 0.3), 2)
        activate("other.app")
        rest(points(1, x: 0.3), 0.5)
        tapBeside()
        XCTAssertEqual(ran(), ["tip"])
        lift()
    }

    func testManyChangesInARow() {
        start([rule("swipe", swipe3, in: ["other.app"]), rule("hold", hold)])
        land(points(3, x: 0.3))
        for index in 0..<20 {
            activate(index % 2 == 0 ? "other.app" : front)
            clock += 0.01
            send(points(3, x: 0.3))
        }
        activate("other.app")
        rest(points(3, x: 0.3), 0.05)
        move(points(3, x: 0.3))
        lift()
        XCTAssertEqual(ran(), ["swipe"])
        activate(front)
        land(points(3, x: 0.3))
        for index in 0..<40 {
            activate(index % 2 == 0 ? "other.app" : front)
            rest(points(3, x: 0.3), 0.05)
        }
        lift()
        XCTAssertEqual(ran(), ["hold"], "once")
    }

    func testAChangeWhileASlideIsFollowedLeavesItAlone() {
        let slide = Trigger.trackpadSlide(fingers: 3, axis: .horizontal)
        start([Rule(name: "volume", trigger: slide, actions: [.adjustLevel(level: .volume)]), rule("swipe", swipe2, in: ["other.app"])])
        levels.set(.volume, 0.2)
        let hand = points(3, x: 0.2)
        land(hand)
        move(hand)
        XCTAssertTrue(engine.slider.isSliding)
        engine.slider.waitForLevels()
        let before = levels.value(.volume)
        XCTAssertGreaterThan(before, 0.2)
        activate("other.app")
        for step in 11...16 {
            clock += 0.01
            send(hand.map { var t = $0; t.x += Double(step) * 0.03; return t })
        }
        settle()
        engine.slider.waitForLevels()
        XCTAssertTrue(engine.slider.isSliding)
        XCTAssertGreaterThan(levels.value(.volume), before)
        lift()
        XCTAssertFalse(engine.slider.isSliding)
    }

    // MARK: - Clicks

    func testOnlyAClickRuleThatAppliesMakesAClickEndOtherGestures() {
        let click = Trigger.trackpadClick(fingers: 3)
        let sessions = TouchSessions(settings: GestureSettings())
        let armed: Set<Trigger> = [edge, swipe2, .trackpadTap(fingers: 3)]
        sessions.configure(activeTriggers: armed, settings: GestureSettings())
        let limited = Rule(name: "click", trigger: click, onlyInApps: ["other.app"], actions: [.hideFrontApp])
        let index = RuleIndex(rules: armed.map { Rule(name: "r", trigger: $0, actions: [.hideFrontApp]) } + [limited], excludedApps: [])
        for (app, wanted) in [(front, [edge]), ("other.app", [swipe2])] {
            var fired: [Trigger] = []
            for step in 0...10 {
                let touches = step == 10 ? [] : points(2, x: 0.01 + Double(step) * 0.03)
                fired += sessions.processEvents(TouchFrame(timestamp: Double(step) * 0.01, touches: touches), shouldBegin: { _ in true },
                                                rules: { TouchRules(index: index, context: .front(app)) }).compactMap(\.firedTrigger)
                if step == 1 { sessions.noteClick(device: nil) }
            }
            XCTAssertEqual(fired, wanted, app)
            for step in 0...3 {
                let touches = step == 3 ? [] : points(3, x: 0.4)
                fired = sessions.processEvents(TouchFrame(timestamp: 5 + Double(step) * 0.02, touches: touches), shouldBegin: { _ in true },
                                               rules: { TouchRules(index: index, context: .front(app)) }).compactMap(\.firedTrigger)
                if step == 1 { sessions.noteClick(device: nil) }
                XCTAssertEqual(fired, [], "a physical click is never a tap, \(app)")
            }
        }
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

    // MARK: - The visualizer, more (rule 16)

    private func pinch(_ count: Int, turning: Double = 0, spreading: Double = 0) {
        func at(_ step: Int) -> [TouchPoint] {
            let radius = 0.15 + spreading * Double(step) / 10
            return (0..<count).map { index in
                let angle = Double(index) * 2 * .pi / Double(count) + turning * Double(step) / 10
                return TouchPoint(id: index + 1, x: 0.5 + radius * cos(angle) * 0.72, y: 0.5 + radius * sin(angle),
                                  size: 0.8, phase: .touching)
            }
        }
        land(at(0))
        for step in 1...10 {
            clock += 0.02
            send(at(step))
        }
        lift()
    }

    private func drag(_ count: Int, from: (Double, Double), by: (Double, Double), rest seconds: Double = 0) {
        func at(_ step: Int) -> [TouchPoint] {
            points(count, x: from.0).map { var t = $0; t.y += from.1 - 0.4 + by.1 * Double(step) / 10; t.x += by.0 * Double(step) / 10; return t }
        }
        land(at(0))
        rest(at(0), seconds)
        for step in 1...10 {
            clock += 0.01
            send(at(step))
        }
        lift()
    }

    private func tipTapRight() {
        let tapper = TouchPoint(id: 2, x: 0.45, y: 0.4, size: 0.8, phase: .touching)
        land(points(1, x: 0.3))
        rest(points(1, x: 0.3), 0.5)
        send(points(1, x: 0.3) + [tapper])
        rest(points(1, x: 0.3) + [tapper], 0.05)
        clock += 0.01
        send(points(1, x: 0.3))
        lift()
    }

    /// Every kind of trigger whose rule is for another app: the visualizer says so.
    func testTheVisualizerGivesTheReasonForEveryKindOfDeadRule() {
        let kinds: [(Trigger, () -> Void)] = [
            (.trackpadTap(fingers: 1), { self.tap(1) }),
            (.trackpadTap(fingers: 2), { self.tap(2) }),
            (.trackpadTap(fingers: 3), { self.tap(3) }),
            (.trackpadDoubleTap(fingers: 2), { self.tap(2) }),
            (.trackpadDoubleTap(fingers: 3), { self.tap(3) }),
            (.trackpadSwipe(fingers: 2, direction: .right), { self.swipe(2) }),
            (.trackpadSwipe(fingers: 2, direction: .upRight), { self.drag(2, from: (0.3, 0.3), by: (0.2, 0.29)) }),
            (.trackpadSwipe(fingers: 3, direction: .right), { self.swipe(3) }),
            (.trackpadSwipe(fingers: 3, direction: .downRight), { self.drag(3, from: (0.3, 0.5), by: (0.2, -0.29)) }),
            (.trackpadPinch(fingers: 2, direction: .outward), { self.pinch(2, spreading: 0.12) }),
            (.trackpadPinch(fingers: 3, direction: .inward), { self.pinch(3, spreading: -0.09) }),
            (.trackpadEdgeSlide(edge: .left), { self.drag(1, from: (0.01, 0.3), by: (0, 0.4)) }),
            (.trackpadEdgeSwipe(edge: .left), { self.swipe(2, from: 0.01) }),
            (.trackpadSlide(fingers: 3, axis: .horizontal), { self.swipe(3) }),
            (.trackpadTurn(fingers: 2), { self.pinch(2, turning: 1.2) }),
            (.trackpadSpread(fingers: 2), { self.pinch(2, spreading: 0.12) }),
            (.trackpadRotate(fingers: 2, direction: .counterclockwise), { self.pinch(2, turning: 1.2) }),
            (.trackpadHold(fingers: 3), { self.drag(3, from: (0.3, 0.4), by: (0, 0), rest: 0.8) }),
            (.trackpadTipTap(resting: 1, side: .right), { self.tipTapRight() }),
            (.shape(ReadyMadeShape.allCases[0].rawValue, way: ShapeWay(fingers: 3)), {}),
        ]
        for (trigger, gesture) in kinds {
            h.tearDown()
            build(.magicTrackpad)
            var draw = gesture
            if case .trackpadShape(let id, _, _) = trigger { draw = { self.draw(id) } }
            var dead = rule("dead", trigger, in: ["other.app"])
            if trigger.isContinuous { dead.actions = [.adjustLevel(level: .volume)] }
            start([dead])
            let verdict = verdict(after: draw)
            guard case .handled(let shown, .onlyInOtherApps)? = verdict else {
                XCTFail("\(trigger): \(String(describing: verdict))")
                continue
            }
            if case .trackpadDoubleTap(let fingers, _) = trigger {
                XCTAssertEqual(shown.tapZone.map { _ in shown.withTapZone(nil) } ?? shown, .trackpadTap(fingers: fingers))
            } else {
                XCTAssertEqual(shown.tapZone.map { _ in shown.withTapZone(nil) } ?? shown, trigger)
            }
            XCTAssertEqual(ran(), [], "\(trigger)")
        }
    }

    private func draw(_ shape: String) {
        guard let template = ShapeLibrary.readyMade.template(for: shape) else { return XCTFail("no shape") }
        let path = template.preview
        func at(_ point: ShapePoint) -> [TouchPoint] {
            (0..<3).map { TouchPoint(id: $0 + 1, x: 0.35 + point.x * 0.3 + Double($0) * 0.04, y: 0.3 + point.y * 0.4, size: 0.8, phase: .touching) }
        }
        land(at(path[0]))
        for point in path {
            clock += 0.01
            send(at(point))
        }
        lift()
    }

    func testAnExpiredTapWhoseOwnRuleIsForAnotherAppSaysSo() {
        start([rule("single", .trackpadTap(fingers: 3), in: ["other.app"]), rule("double", .trackpadDoubleTap(fingers: 3))])
        let verdict = verdict {
            tap(3)
            let waited = expectation(description: "the wait ran out")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { waited.fulfill() }
            wait(for: [waited], timeout: 5)
        }
        guard case .handled(_, .onlyInOtherApps)? = verdict else { return XCTFail("\(String(describing: verdict))") }
    }

    func testAVisualizerOpenedDuringATouchGivesTheSameReason() {
        start([rule("swipe", swipe3, in: ["other.app"])])
        var latest: TouchVerdict?
        engine.onTouchVisualizer = { if let verdict = $0.latest?.verdict { latest = verdict } }
        land(points(3, x: 0.3))
        rest(points(3, x: 0.3), 0.2)
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: .ui), .ok)
        settle()
        move(points(3, x: 0.3))
        lift()
        let drained = expectation(description: "main")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(latest, .handled(swipe3, .onlyInOtherApps))
    }
}
