import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// Complex rules in the engine (#108, ADR-0053): a variable changes where the rule is decided, a rule whose conditions do not hold
/// does not exist for any kind of trigger, and a mode has a way out. Fakes only: no key is posted, no real config or keychain is read.
final class ComplexRulesEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")
    private let front = "test.front"
    private let nav = "navigation"

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func shortcut(_ key: String, _ modifiers: [KeyModifier] = []) -> Trigger {
        .keyboardShortcut(combo: KeyCombo(key: key, modifiers: modifiers))
    }
    private func on(_ name: String) -> RuleCondition { RuleCondition(variable: name) }

    /// Rules saved in the Rules window: the user wrote them, so they are approved.
    private func start(_ rules: [Rule], keySender: KeySending = NoKeySending(), levels: SystemLevelAccess = NoSystemLevels(),
                       pointer: PointerHolding = NoPointerHold()) throws {
        let approved = Set(rules.map(\.fingerprint))
        h = EngineHarness(ruleApprovals: MainThreadOnlyApprovalStore(approved: approved, unreadableReason: nil), levels: levels, pointer: pointer,
                          keySender: keySender)
        let data = try JSONEncoder().encode(RuleFile(profile: "default", rules: rules))
        try data.write(to: h.store.ruleFileURL("default"), options: .atomic)
        engine.start()
        engine.frontApp.bundleID.set(front)
    }

    private func drainActions() -> [Action] {
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        return h.handler.take().filter { $0 != sentinel }
    }

    /// What was posted to main (the status count) has run.
    private func flushMain() {
        let done = expectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private func variables() -> [ActiveVariable] {
        guard case .variables(let list) = engine.execute(.getVariables, from: .ui) else { XCTFail("no list"); return [] }
        return list
    }

    private func fire(_ trigger: Trigger) -> Bool? { h.keyboard.context?.fire(trigger, reportUnmatched: false) }

    // MARK: - A variable changes where the rule is decided (ADR-0053 point 3)

    func testTheNextKeySeesTheNewValueWhileTheActionQueueIsBlocked() throws {
        let block = Rule(name: "Block", trigger: shortcut("b", [.cmd]), actions: [.delay(seconds: 1.5), .quitFrontApp])
        let setter = Rule(name: "Setter", trigger: shortcut("n", [.ctrl, .opt]), actions: [.toggleVariable(name: nav)])
        let down = Rule(name: "Down", trigger: shortcut("j"), actions: [.openApp(bundleID: "test.down")], conditions: [on(nav)])
        try start([block, setter, down])
        // Once true on a slow CI machine (#203): the engine's start swallowed typed keys while it looked for a left Command.
        let first = fire(shortcut("j"))
        XCTAssertEqual(first, false, "navigation is off: j is typed; variables \(variables()), last event \(engine.status.lastEvent ?? "none")")
        XCTAssertEqual(fire(shortcut("b", [.cmd])), true)
        // The queue now sleeps for 1.5 s. Nothing it has to do has been done.
        XCTAssertEqual(fire(shortcut("n", [.ctrl, .opt])), true)
        XCTAssertEqual(variables(), [ActiveVariable(name: nav, value: "on")], "changed at once")
        XCTAssertEqual(fire(shortcut("j")), true, "the very next key sees it, the queue still blocked")
        XCTAssertEqual(h.handler.performed, [], "nothing of the queue has run yet: the queue is what is blocked")
        XCTAssertEqual(fire(shortcut("n", [.ctrl, .opt])), true)
        XCTAssertEqual(fire(shortcut("j")), false, "switched off again, also at once")
        XCTAssertEqual(drainActions(), [.quitFrontApp, .openApp(bundleID: "test.down")], "then the queue runs in order, without a variable action")
    }

    func testAVariableActionChangesFirstWhereverItStandsAndNeverReachesTheQueue() throws {
        let rule = Rule(name: "Late", trigger: shortcut("n", [.ctrl]),
                        actions: [.delay(seconds: 1), .hideFrontApp, .setVariable(name: nav, value: "insert"), .toggleVariable(name: "other")])
        let test = Rule(name: "Test", trigger: shortcut("t"), actions: [.quitFrontApp], conditions: [RuleCondition(variable: nav, value: "insert")])
        try start([rule, test])
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        XCTAssertEqual(variables(), [ActiveVariable(name: nav, value: "insert"), ActiveVariable(name: "other", value: "on")])
        XCTAssertEqual(fire(shortcut("t")), true, "after a delay in the same rule, the variable was already set")
        XCTAssertEqual(drainActions(), [.hideFrontApp, .quitFrontApp], "variable actions are not queued")
    }

    func testTheQueueNeverRunsAVariableActionEvenIfOneReachesIt() {
        // The engine takes them out before queueing; the queue itself skips them too, so a later change cannot run one from there.
        let executor = ActionExecutor()
        let handler = RecordingActionHandler()
        executor.setHandlers([handler])
        let done = handler.expectation(for: .hideFrontApp, in: self)
        executor.run([.setVariable(name: nav, value: "on"), .toggleVariable(name: nav), .hideFrontApp])
        wait(for: [done], timeout: 5)
        XCTAssertEqual(handler.performed, [.hideFrontApp])
    }

    func testARuleWithOnlyVariableActionsQueuesNothing() throws {
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: [.setVariable(name: nav, value: "on")])])
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        XCTAssertEqual(drainActions(), [])
    }

    func testTwoThreadsTogglingLoseNoToggle() throws {
        try start([Rule(name: "Flip", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])])
        let rounds = 400
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            for _ in 0..<rounds {
                if index == 0 { _ = h.keyboard.context?.fire(shortcut("n", [.ctrl]), reportUnmatched: false) }
                else { engine.variables.apply([.toggleVariable(name: nav)]) }
            }
        }
        XCTAssertEqual(variables(), [], "an even number of toggles from two threads: off, none lost")
        _ = drainActions()
    }

    // MARK: - The way out (ADR-0053 point 8)

    func testPauseAndStartTurnEveryVariableOff() throws {
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])])
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        flushMain()
        XCTAssertEqual(engine.status.variablesOn, 1)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(variables(), [], "Pause: everything off")
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(variables(), [], "and resuming does not bring a mode back")
        flushMain()
        XCTAssertEqual(engine.status.variablesOn, 0)
        // A start: all off, whatever was set before.
        engine.variables.apply([.setVariable(name: nav, value: "on")])
        let second = EngineHarness(root: h.root)
        defer { second.tearDown() }
        second.engine.variables.apply([.setVariable(name: nav, value: "on")])
        second.engine.start()
        XCTAssertEqual(second.engine.variables.snapshot(), VariableValues(), "after a start, all off")
    }

    func testAfterPauseNoVariableIsOnWhateverAThreadThatFiresAllTheTimeDoes() throws {
        let flip = Rule(name: "Flip", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav), .setVariable(name: "other", value: "on")])
        try start([flip])
        let stop = Atomic(false)
        let keyboard = try XCTUnwrap(h.keyboard.context)
        let exited = DispatchSemaphore(value: 0)
        let pressed = shortcut("n", [.ctrl])
        let firing = Thread {
            while !stop.value { _ = keyboard.fire(pressed, reportUnmatched: false) }
            exited.signal()
        }
        firing.start()
        // It is gone before the engine is.
        defer {
            stop.set(true)
            XCTAssertEqual(exited.wait(timeout: .now() + 10), .success)
        }
        for round in 0..<150 {
            XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
            XCTAssertEqual(engine.variables.snapshot(), VariableValues(), "round \(round): off at the moment Pause returns")
            Thread.sleep(forTimeInterval: 0.002)
            XCTAssertEqual(engine.variables.snapshot(), VariableValues(), "round \(round): and still off while paused: a rule decided before Pause set nothing after it")
            XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
            // One snapshot: the thread goes on firing, so two would be two different moments.
            let resumed = engine.variables.snapshot()
            XCTAssertTrue(resumed.isEmpty || resumed.value(of: "other") == "on", "round \(round): after resuming, nothing yet or all that the rule sets, never a part")
            Thread.sleep(forTimeInterval: 0.001)
        }
        stop.set(true)
        _ = drainActions()
    }

    func testARuleThatReachesItsVariableActionsAfterPauseSetsNothing() throws {
        // The deterministic form of the race: the decision is made before Pause, the actions are applied after it, so what runs them
        // is called here as the input thread would; the store refuses under its own lock.
        let actions: [Action] = [.toggleVariable(name: nav), .setVariable(name: "x", value: "on"), .hideFrontApp]
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: actions)])
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        engine.runActions(actions)
        XCTAssertEqual(variables(), [], "nothing set while Pause is on")
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.runRule(name: "Mode"), from: .ui), .ok)
        XCTAssertEqual(variables().count, 2, "and after the Pause, they work again")
        _ = drainActions()
    }

    func testWhilePausedKeysAndVariablesFailWithThePausedReasonAfterThePermissionChecks() throws {
        let modeOnly = Rule(name: "ModeOnly", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])
        let mixed = Rule(name: "Mixed", trigger: shortcut("m", [.ctrl]), actions: [.toggleVariable(name: nav), .hideFrontApp])
        let sender = RecordingSender()
        try start([modeOnly, mixed], keySender: sender)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        let paused = CommandResult.failed(message: Engine.pausedMessage)
        XCTAssertEqual(engine.execute(.runActions(actions: [.setVariable(name: nav, value: "on")]), from: .ui), paused)
        XCTAssertEqual(engine.execute(.runActions(actions: [.pressKeys(combos: combos("a"))]), from: .ui), paused)
        XCTAssertEqual(engine.execute(.runRule(name: "ModeOnly"), from: .ui), paused, "a rule that only changes variables")
        // A rule that changes a variable and does something else too does nothing either (#129), like `runActions`.
        XCTAssertEqual(engine.execute(.runRule(name: "Mixed"), from: .ui), paused)
        XCTAssertEqual(drainActions(), [], "and nothing of it ran")
        XCTAssertEqual(engine.execute(.runActions(actions: [.hideFrontApp]), from: .ui), .ok)
        // Permission first: a transport that may not do it is told so, not that Dexterity is paused.
        guard case .denied = engine.execute(.runActions(actions: [.setVariable(name: nav, value: "on")]), from: .cli) else { return XCTFail("denied expected") }
        guard case .denied = engine.execute(.runRule(name: "ModeOnly"), from: .url) else { return XCTFail("a link may not run a rule that is not for links") }
        _ = drainActions()
        XCTAssertEqual(variables(), [])
    }

    func testResumingWhenNothingIsPausedChangesNothing() throws {
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])])
        engine.variables.apply([.setVariable(name: nav, value: "on")])
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(variables().map(\.name), [nav], "nothing was paused: nothing is cleared")
    }

    func testResumingClearsWhatHappenedWhilePaused() throws {
        try start([Rule(name: "Keys", trigger: shortcut("k"), actions: [.hideFrontApp])])
        engine.variables.apply([.setVariable(name: "before", value: "on")])
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        // Something sets one while paused (a store written by another path): resuming turns it off too.
        engine.variables.apply([.setVariable(name: "meanwhile", value: "on")])
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(variables(), [])
    }

    func testTheGestureCheckAndTheDrawingRecorderKeepTheVariables() throws {
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])])
        engine.variables.apply([.setVariable(name: nav, value: "on")])
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok, "holds the rules back")
        XCTAssertEqual(variables().map(\.name), [nav], "ADR-0053 point 8 names only a start and the user's Pause")
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.setGestureCheck(arm: [.trackpadHold(fingers: 3)], holdRules: true), from: .ui), .ok)
        XCTAssertEqual(variables().map(\.name), [nav])
        XCTAssertEqual(engine.execute(.setGestureCheck(arm: [], holdRules: false), from: .ui), .ok)
        XCTAssertEqual(variables().map(\.name), [nav])
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(variables(), [], "the user's Pause does")
    }

    func testAVariableCannotBeSetFromALinkAScriptTheCommandLineOrAnAgent() throws {
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])])
        for action in [Action.setVariable(name: nav, value: "on"), .toggleVariable(name: nav)] {
            for transport in [Transport.url, .http, .cli, .mcp] {
                XCTAssertEqual(transport.decision(for: .runActions(actions: [.hideFrontApp, action])), .deny, "\(transport)")
                guard case .denied = engine.execute(.runActions(actions: [action]), from: transport, confirmed: true) else { return XCTFail("\(transport)") }
            }
            XCTAssertEqual(Transport.ui.decision(for: .runActions(actions: [action])), .allow)
        }
        XCTAssertEqual(variables(), [])
        // Running an allowed rule by name, which sets one, stays as it is.
        XCTAssertEqual(Transport.url.decision(for: .runRule(name: "Mode")), .allow)
        XCTAssertEqual(Transport.cli.decision(for: .runRule(name: "Mode")), .allow)
        XCTAssertEqual(engine.execute(.runRule(name: "Mode"), from: .cli), .ok)
        XCTAssertEqual(variables().map(\.name), [nav])
    }

    func testTurnAllOffClearsEverythingAndIsForTheAppsWindowsOnly() throws {
        try start([Rule(name: "Mode", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: nav)])])
        engine.variables.apply([.setVariable(name: "a", value: "on"), .setVariable(name: "b", value: "x")])
        XCTAssertEqual(variables().count, 2)
        for transport in [Transport.url, .http, .cli, .mcp] {
            guard case .denied = engine.execute(.turnAllVariablesOff, from: transport) else { return XCTFail("\(transport)") }
            guard case .denied = engine.execute(.getVariables, from: transport) else { return XCTFail("\(transport)") }
        }
        XCTAssertEqual(variables().count, 2, "denied means untouched")
        XCTAssertEqual(Command.turnAllVariablesOff.risk, .modify, "it changes how the keyboard behaves")
        XCTAssertEqual(Command.getVariables.risk, .read)
        XCTAssertEqual(engine.execute(.turnAllVariablesOff, from: .ui), .ok)
        XCTAssertEqual(variables(), [])
        flushMain()
        XCTAssertEqual(engine.status.variablesOn, 0)
    }

    func testAReloadKeepsWhatARuleStillMentionsAndForgetsTheRest() throws {
        let both = Rule(name: "Both", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: "kept"), .toggleVariable(name: "dropped")])
        let rest = Rule(name: "Rest", trigger: shortcut("k"), actions: [.hideFrontApp], conditions: [on("kept")])
        try start([both, rest])
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        XCTAssertEqual(variables().map(\.name), ["dropped", "kept"])
        // The file is edited: "dropped" is no longer mentioned anywhere.
        var only = both
        only.actions = [.toggleVariable(name: "kept")]
        let data = try JSONEncoder().encode(RuleFile(profile: "default", rules: [only, rest]))
        try data.write(to: h.store.ruleFileURL("default"), options: .atomic)
        h.clock.advance(5)
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(variables().map(\.name), ["kept"], "forgotten, and the other kept its value")
        XCTAssertEqual(fire(shortcut("k")), true)
        _ = drainActions()
    }

    func testTheStatusAndWhatIsShownCarryNoNamesOrValues() throws {
        let secret = "secretmode-\(UUID().uuidString.prefix(8))"
        let rule = Rule(name: "Tidy", trigger: shortcut("n", [.ctrl]), actions: [.setVariable(name: secret, value: "valuecode")])
        let tester = Rule(name: "Tester", trigger: shortcut("t"), actions: [.hideFrontApp], conditions: [on(secret)])
        try start([rule, tester])
        let seen = LockedList()
        engine.onStatusChange = { status in seen.add((try? JSONEncoder().encode(status)).map { String(decoding: $0, as: UTF8.self) } ?? "") }
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        let published = expectation(description: "status")
        DispatchQueue.main.async { published.fulfill() }
        wait(for: [published], timeout: 5)
        let all = seen.items + [String(decoding: try JSONEncoder().encode(engine.status), as: UTF8.self), engine.status.lastEvent]
        for text in all {
            XCTAssertFalse(text.contains(secret), "the status never names a variable")
            XCTAssertFalse(text.contains("valuecode"), "nor a value")
        }
        XCTAssertEqual(engine.status.variablesOn, 1, "only how many")
        XCTAssertEqual(engine.status.lastEvent, "\(shortcut("n", [.ctrl]).title) → Tidy")
        _ = drainActions()
    }

    // MARK: - A rule whose conditions do not hold does not exist (ADR-0053 point 3)

    func testEveryKindOfTriggerIgnoresARuleWhoseConditionsDoNotHold() throws {
        let tap2 = Trigger.trackpadDoubleTap(fingers: 2)
        let click = Trigger.trackpadClick(fingers: 3)
        let triggers: [Trigger] = [
            shortcut("j"), .trackpadTap(fingers: 3), tap2, .trackpadSwipe(fingers: 3, direction: .left), .trackpadPinch(fingers: 2, direction: .inward),
            .trackpadRotate(fingers: 2, direction: .clockwise), .trackpadHold(fingers: 3), .trackpadEdgeSwipe(edge: .left),
            .trackpadTipTap(resting: 1, side: .left), .trackpadForceClick(fingers: 1), .trackpadShape(shape: "circle", fingers: 3, modifiers: nil),
            .doublePress("a"), .chord("j", "k"), click
        ]
        var rules = triggers.enumerated().map { number, trigger in
            Rule(name: "R\(number)", trigger: trigger, actions: [.quitFrontApp], suppressClick: trigger.isClick, conditions: [on(nav)])
        }
        let slide = Rule(name: "Slide", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .brightness)], conditions: [on(nav)])
        rules.append(slide)
        try start(rules)
        let trackpad = try XCTUnwrap(h.trackpad.context)
        for trigger in triggers where trigger.sourceModuleID == "trackpad" && !trigger.isClick {
            XCTAssertEqual(trackpad.fireExplained(trigger), Fired(accepted: false, outcome: .conditionsNotMet), "\(trigger)")
        }
        XCTAssertEqual(h.keyboard.context?.fire(shortcut("j"), reportUnmatched: false), false)
        // No tap waits for a second one, no click is kept back, no slide begins.
        XCTAssertFalse(trackpad.mayWaitForDoubleTap(tap2))
        let decision = trackpad.clickDown(click, windows: ClickWindows(underPointer: 0, handling: 0), explain: true)
        XCTAssertEqual(decision, ClickDecision(plan: .pass, outcome: .conditionsNotMet), "the click goes on, nothing is kept back")
        XCTAssertFalse(trackpad.beginContinuous(.trackpadEdgeSlide(edge: .left), device: 1))
        XCTAssertEqual(trackpad.beginContinuousExplained(.trackpadEdgeSlide(edge: .left), device: 1),
                       Fired(accepted: false, outcome: .conditionsNotMet), "not 'could not start': there is no rule for it now")
        XCTAssertEqual(drainActions(), [])
        // The condition holds: each is found, in the same context.
        engine.variables.apply([.setVariable(name: nav, value: "on")])
        for trigger in triggers where trigger.sourceModuleID == "trackpad" && !trigger.isClick {
            XCTAssertEqual(trackpad.fireExplained(trigger).accepted, true, "\(trigger)")
        }
        XCTAssertTrue(trackpad.mayWaitForDoubleTap(tap2))
        XCTAssertEqual(trackpad.clickDown(click, windows: ClickWindows(underPointer: 0, handling: 0), explain: true).plan, .swallowed)
        _ = drainActions()
    }

    func testASlideChecksItsConditionsOnceAtItsStart() throws {
        let rule = Rule(name: "Slide", trigger: .trackpadSlide(fingers: 3, axis: .vertical), actions: [.adjustLevel(level: .volume)], conditions: [on(nav)])
        try start([rule], levels: FakeLevels(), pointer: FakePointer())
        let trackpad = try XCTUnwrap(h.trackpad.context)
        let slide = Trigger.trackpadSlide(fingers: 3, axis: .vertical)
        XCTAssertEqual(trackpad.beginContinuousExplained(slide, device: 1), Fired(accepted: false, outcome: .conditionsNotMet))
        engine.variables.apply([.setVariable(name: nav, value: "on")])
        XCTAssertEqual(trackpad.beginContinuousExplained(slide, device: 1), Fired(accepted: true, outcome: .ran(rule: "Slide")))
        // Once begun it goes on, whatever the variable does meanwhile: only its start looked.
        engine.variables.apply([.setVariable(name: nav, value: "off")])
        XCTAssertTrue(engine.slider.isSliding, "the slide under way is not ended by a variable")
        engine.slider.endAll()
    }

    func testTheNextRuleOfTheSameTriggerRunsWhenTheFirstOnesConditionsFail() throws {
        let special = Rule(name: "Special", trigger: shortcut("j"), actions: [.openApp(bundleID: "test.special")], conditions: [on(nav)])
        let plain = Rule(name: "Plain", trigger: shortcut("j"), actions: [.openApp(bundleID: "test.plain")])
        try start([plain, special])
        XCTAssertEqual(fire(shortcut("j")), true)
        XCTAssertEqual(drainActions(), [.openApp(bundleID: "test.plain")])
        engine.variables.apply([.setVariable(name: nav, value: "on")])
        XCTAssertEqual(fire(shortcut("j")), true)
        XCTAssertEqual(drainActions(), [.openApp(bundleID: "test.special")], "a rule with conditions before one without, whatever the file's order")
    }

    func testARuleThatCouldNotBeReadBackIsRefusedAndNothingIsWritten() throws {
        try start([])
        let url = h.store.ruleFileURL("default")
        let before = try? Data(contentsOf: url)
        let tooLong = String(repeating: "x", count: 41)
        for rule in [Rule(name: "A", trigger: shortcut("j"), actions: [.hideFrontApp], conditions: [on(tooLong)]),
                     Rule(name: "B", trigger: shortcut("j"), actions: [.setVariable(name: "", value: "on")]),
                     Rule(name: "C", trigger: shortcut("j"), actions: [.pressKeys(combos: combos("a") + combos("b") + (0..<31).map { _ in KeyCombo(key: "c", modifiers: []) })])] {
            guard case .failed = engine.execute(.upsertRule(rule: rule), from: .ui) else { return XCTFail(rule.name) }
        }
        guard case .failed = engine.execute(.runActions(actions: [.toggleVariable(name: tooLong)]), from: .ui) else { return XCTFail() }
        XCTAssertEqual(try? Data(contentsOf: url), before, "nothing written")
        XCTAssertEqual(variables(), [])
    }

    func testRunByNameIgnoresConditionsAsItIgnoresTheApp() throws {
        let rule = Rule(name: "ByName", trigger: shortcut("j"), onlyInApps: ["test.other"], actions: [.quitFrontApp], conditions: [on(nav)])
        try start([rule])
        XCTAssertEqual(engine.execute(.runRule(name: "ByName"), from: .ui), .ok)
        XCTAssertEqual(drainActions(), [.quitFrontApp])
    }

    // MARK: - Press several keys (ADR-0053 point 1)

    final class RecordingSender: KeySending, @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [KeyCombo] = []
        private var threads: Set<String> = []
        var onPress: ((Int) -> Void)?
        var combos: [KeyCombo] { lock.lock(); defer { lock.unlock() }; return storage }
        var threadNames: Set<String> { lock.lock(); defer { lock.unlock() }; return threads }
        func press(_ combo: KeyCombo) -> Bool {
            lock.lock()
            storage.append(combo)
            let count = storage.count
            threads.insert(Thread.current.name ?? "unnamed")
            lock.unlock()
            onPress?(count)
            return true
        }
    }

    private func combos(_ keys: String...) -> [KeyCombo] { keys.map { KeyCombo(key: $0, modifiers: $0 == "z" ? [.cmd] : []) } }

    func testPressKeysPostsEveryKeyInOrderOnTheActionQueueAfterAnApproval() throws {
        let sender = RecordingSender()
        let rule = Rule(name: "Keys", trigger: shortcut("n", [.ctrl]), actions: [.pressKeys(combos: combos("a", "b", "z", "c"))])
        h = EngineHarness(ruleApprovals: MainThreadOnlyApprovalStore(approved: [], unreadableReason: nil), keySender: sender)
        try JSONEncoder().encode(RuleFile(profile: "default", rules: [rule])).write(to: h.store.ruleFileURL("default"), options: .atomic)
        engine.start()
        engine.frontApp.bundleID.set(front)
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), false, "waits for an approval like Send shortcut: nothing runs")
        XCTAssertEqual(sender.combos, [])
        let waiting = engine.execute(.listWaitingRules, from: .ui)
        guard case .waitingRules(let list) = waiting, let entry = list.first else { return XCTFail("\(waiting)") }
        XCTAssertEqual(engine.execute(.approveRules(fingerprints: [entry.fingerprint]), from: .ui), .ok)
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        _ = drainActions()
        XCTAssertEqual(sender.combos, combos("a", "b", "z", "c"), "in order, none left out")
        XCTAssertFalse(sender.threadNames.contains("app.dexterity.input"))
    }

    func testPressKeysStopsBeforeTheNextKeyWhenPausedOrQuit() throws {
        let sender = RecordingSender()
        let rule = Rule(name: "Keys", trigger: shortcut("n", [.ctrl]), actions: [.pressKeys(combos: combos("a", "b", "c", "d", "e"))])
        try start([rule], keySender: sender)
        // Paused in the middle of the sequence (from the posting thread: a real Pause comes from main at some moment).
        let paused = engine
        sender.onPress = { count in
            if count == 2 { DispatchQueue.main.sync { _ = paused.execute(.setPaused(paused: true), from: .ui) } }
        }
        // Queue blocked first: the Pause comes while the sequence runs, not before.
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true)
        let deadline = Date().addingTimeInterval(5)
        while sender.combos.count < 2, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        // The closure above blocks on main; give it a turn.
        let settled = expectation(description: "settled")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertEqual(sender.combos.count, 2, "the sequence stopped before the third key, each key posted whole: \(sender.combos)")
    }

    func testPressKeysPostsNothingWhilePausedAndNothingAfterQuit() throws {
        let sender = RecordingSender()
        let block = Rule(name: "Block", trigger: shortcut("b", [.cmd]), actions: [.delay(seconds: 0.6), .hideFrontApp])
        let keys = Rule(name: "Keys", trigger: shortcut("n", [.ctrl]), actions: [.pressKeys(combos: combos("a", "b"))])
        try start([block, keys], keySender: sender)
        XCTAssertEqual(fire(shortcut("b", [.cmd])), true)
        XCTAssertEqual(fire(shortcut("n", [.ctrl])), true, "queued behind the delay")
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok, "paused while the keys wait in the queue")
        _ = drainActions()
        XCTAssertEqual(sender.combos, [], "a sequence that was waiting in the queue posts nothing once paused")
        engine.stop()
        let quit = RecordingSender()
        XCTAssertEqual(KeySequence.press(combos("a", "b"), with: quit, shouldStop: { true }), 0)
    }

    func testACutShortSequenceEndsTheRestOfThatRulesActions() {
        let executor = ActionExecutor()
        let handler = RecordingActionHandler()
        executor.setHandlers([handler])
        let sender = RecordingSender()
        executor.keySender = sender
        let stopAfterOne = Atomic(false)
        sender.onPress = { count in if count == 1 { stopAfterOne.set(true) } }
        executor.shouldStopKeys = { stopAfterOne.value }
        let sentinel = handler.expectation(for: .quitFrontApp, in: self)
        executor.run([.pressKeys(combos: combos("a", "b", "c")), .hideFrontApp])
        executor.run([.quitFrontApp])
        wait(for: [sentinel], timeout: 5)
        XCTAssertEqual(sender.combos.count, 1)
        XCTAssertEqual(handler.performed, [.quitFrontApp], "hide never ran: what follows the keys follows all of them; the next rule is not affected")
        // A whole sequence lets the rest run.
        stopAfterOne.set(false)
        sender.onPress = nil
        let done = handler.expectation(for: .hideFrontApp, in: self)
        executor.run([.pressKeys(combos: combos("a", "b")), .hideFrontApp])
        wait(for: [done], timeout: 5)
        // So does a key that cannot be posted end it.
        final class Failing: KeySending { func press(_ combo: KeyCombo) -> Bool { false } }
        executor.keySender = Failing()
        executor.shouldStopKeys = { false }
        let after = handler.expectation(for: .openApp(bundleID: "x"), in: self)
        executor.run([.pressKeys(combos: combos("a")), .hideFrontApp])
        executor.run([.openApp(bundleID: "x")])
        wait(for: [after], timeout: 5)
        XCTAssertEqual(handler.performed.filter { $0 == .hideFrontApp }.count, 1, "only the complete sequence's hide ran")
    }

    /// #129: no variable changes while the Mac is asleep, by name or by a gesture decided just before.
    func testNoVariableChangesWhileAsleep() throws {
        let mixed = Rule(name: "Mixed", trigger: shortcut("m", [.ctrl]), actions: [.setVariable(name: nav, value: "on"), .hideFrontApp])
        let empty = Rule(name: "Empty", trigger: shortcut("e", [.ctrl]), actions: [])
        try start([mixed, empty])
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        defer {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            flushMain()
        }
        flushMain()
        XCTAssertEqual(engine.execute(.runRule(name: "Mixed"), from: .ui), .failed(message: Engine.pausedMessage))
        XCTAssertNotEqual(engine.execute(.runRule(name: "Empty"), from: .ui), .failed(message: Engine.pausedMessage), "it changes and presses nothing")
        _ = fire(shortcut("m", [.ctrl]))
        XCTAssertEqual(variables(), [])
        // Decided just before the Mac went to sleep: the actions arrive after it.
        engine.runActions([.setVariable(name: nav, value: "on")])
        XCTAssertEqual(variables(), [])
    }

    func testRunningARuleByNameThatPressesKeysDoesNotSayOkWhilePaused() throws {
        let rule = Rule(name: "Keys", trigger: shortcut("n", [.ctrl]), actions: [.pressKeys(combos: combos("a"))])
        let sender = RecordingSender()
        try start([rule], keySender: sender)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        guard case .failed = engine.execute(.runRule(name: "Keys"), from: .ui) else { return XCTFail("said ok") }
        _ = drainActions()
        XCTAssertEqual(sender.combos, [])
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.runRule(name: "Keys"), from: .ui), .ok)
        _ = drainActions()
        XCTAssertEqual(sender.combos, combos("a"))
    }

    func testTheSequenceStopsOnAKeyThatCannotBePostedAndNeverPostsMoreThan32() {
        final class Failing: KeySending {
            var posted: [String] = []
            func press(_ combo: KeyCombo) -> Bool {
                if combo.key == "x" { return false }
                posted.append(combo.key)
                return true
            }
        }
        let failing = Failing()
        XCTAssertEqual(KeySequence.press(combos("a", "x", "b"), with: failing, shouldStop: { false }), 1)
        XCTAssertEqual(failing.posted, ["a"], "a part of a sequence is never followed by the rest")
        let many = RecordingSender()
        let long = (0..<40).map { KeyCombo(key: "k\($0)", modifiers: []) }
        XCTAssertEqual(KeySequence.press(long, with: many, shouldStop: { false }), 32)
    }

    func testRunActionsWithKeysOrVariablesIsNotAPlainRun() {
        XCTAssertEqual(Command.runActions(actions: [.pressKeys(combos: combos("a"))]).risk, .execute)
        XCTAssertEqual(Command.runActions(actions: [.toggleVariable(name: "a")]).risk, .modify)
        XCTAssertEqual(Transport.http.decision(for: .runActions(actions: [.pressKeys(combos: combos("a"))])), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: .runActions(actions: [.toggleVariable(name: "a")])), .deny, "a variable is set by a rule or by the user (ADR-0053 point 9)")
    }

    // MARK: - Nothing about a variable is logged

    func testNoLogLineInTheFilesThatHandleVariablesInterpolatesOne() throws {
        let words = ["variable", "condition", "setvariable", "togglevariable", "mentioned", "values"]
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        // Every file of the menu, however it is cut.
        let menuFiles = try FileManager.default.contentsOfDirectory(atPath: repo.appendingPathComponent("App/Sources/Menu").path)
            .filter { $0.hasSuffix(".swift") }.map { "App/Sources/Menu/" + $0 }
        XCTAssertGreaterThan(menuFiles.count, 4, "the menu's files are not where the scan looks")
        let files = ["Kit/Sources/DexterityEngine/Core/Engine.swift", "Kit/Sources/DexterityEngine/Actions/ActionExecutor.swift",
                     "Kit/Sources/DexterityCore/Model/Variables.swift", "Kit/Sources/DexterityCore/Model/Rule.swift",
                     "Kit/Sources/DexterityCore/Model/Actions.swift", "Kit/Sources/DexterityCore/Model/RuleIndex.swift",
                     "Kit/Sources/DexterityCore/Editor/RuleWarnings.swift", "Kit/Sources/DexterityCore/Approvals/ApprovalDisplay.swift",
                     "App/Sources/RuleEditor/ConditionViews.swift", "App/Sources/RuleEditor/ActionViews.swift"] + menuFiles
        var checked = 0
        for path in files {
            let url = repo.appendingPathComponent(path)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            checked += 1
            for call in ["dexLog(", "print(", "NSLog(", "os_log(", "Logger("] {
                var from = text.startIndex
                while let range = text.range(of: call, range: from..<text.endIndex) {
                    from = range.upperBound
                    var depth = 1
                    var index = range.upperBound
                    while index < text.endIndex, depth > 0 {
                        if text[index] == "(" { depth += 1 } else if text[index] == ")" { depth -= 1 }
                        index = text.index(after: index)
                    }
                    let args = String(text[range.upperBound..<index]).lowercased()
                    for word in words { XCTAssertFalse(args.contains(word), "\(path): \(call)\(args)") }
                }
            }
        }
        XCTAssertGreaterThan(checked, 6)
    }
}

private final class LockedList: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    func add(_ text: String) { lock.lock(); storage.append(text); lock.unlock() }
    var items: [String] { lock.lock(); defer { lock.unlock() }; return storage }
}
