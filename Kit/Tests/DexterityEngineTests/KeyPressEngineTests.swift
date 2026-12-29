import XCTest
import DexterityCore
@testable import DexterityEngine

/// Tap-hold, double presses and keys together with the keyboard module and the engine (#106, ADR-0051): what is armed (only what
/// a rule or a setting asks for), what runs a rule, and every way out that must leave no modifier down and no key held back. A
/// fake tap, a fake poster: no real key is ever posted. Key codes are the keyboard's (0 A, 1 S, 38 J, 40 K, 53 Escape).
final class KeyPressEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private var poster = FakeKeyPoster()
    private let secure = Atomic(false)
    private var module: KeyboardModule!
    private var rulesMade = 0
    private let front = "test.front"
    private let a: UInt16 = 0, s: UInt16 = 1, j: UInt16 = 38, k: UInt16 = 40, escape: UInt16 = 53, command: UInt16 = 55

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start() {
        let secure = self.secure
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster,
                                secureInputIsOn: { secure.value }, now: KeyTest.now, watchInterval: 0.02,
                                modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags })
        poster.keyboard = tap.keyboard
        h = EngineHarness(keyboardModule: module)
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
    }

    private func now() -> TimeInterval { KeyTest.now() }

    @discardableResult
    private func addRule(_ trigger: Trigger, only: [String]? = nil, file: StaticString = #filePath, line: UInt = #line) -> Rule {
        rulesMade += 1
        let rule = Rule(name: "Rule \(rulesMade)", trigger: trigger, onlyInApps: only, actions: [.hideFrontApp])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
        return rule
    }

    private func save(_ settings: KeyPressSettings, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: settings), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
    }

    private func state() throws -> KeyPressState {
        guard case .keyPresses(let state) = h.engine.execute(.getKeyPresses, from: .ui) else {
            XCTFail("no state")
            throw CocoaError(.coderInvalidValue)
        }
        return state
    }

    private func cmdHeld(_ settings: KeyPressSettings = KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])])) {
        save(settings)
    }

    /// `a` held with `s` typed: Command is down.
    private func holdA(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(tap.deliver(.down(a, at: now())), .swallow, file: file, line: line)
        XCTAssertEqual(tap.deliver(.down(s, at: now())), .swallow, "waits for s to come up", file: file, line: line)
        guard case .passAfter(let events, let flags)? = tap.deliver(.up(s, at: now())) else { return XCTFail("a did not take hold", file: file, line: line) }
        XCTAssertEqual(events.map(\.code), [command, s], file: file, line: line)
        XCTAssertTrue(flags.contains(.command), file: file, line: line)
    }

    private func assertLetGo(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(poster.codes, ["55u"], "\(what): Command let go, once", file: file, line: line)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes, ["55u"], "\(what): nothing later", file: file, line: line)
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"], "\(what): posted only on the input thread", file: file, line: line)
    }

    // MARK: - What is armed

    func testWithNoRuleAndNoKeyThePathIsTheOldKeyDownOnlyOne() throws {
        start()
        XCTAssertFalse(tap.isArmed)
        XCTAssertEqual(try state().settings, KeyPressSettings())
        XCTAssertEqual(try state().problems, [])
        // Rules of other kinds arm nothing either.
        addRule(.keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])))
        XCTAssertFalse(tap.isArmed)
    }

    func testARuleWithAChordArmsTheTapAndDeletingItDisarms() {
        start()
        let rule = addRule(.chord("j", "k"))
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        XCTAssertFalse(tap.isArmed)
    }

    func testARuleThatIsOffOrCannotRunArmsNothing() {
        start()
        let rule = Rule(name: "off", enabled: false, trigger: .doublePress("command"), actions: [.showHUD(text: "x")])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        addRule(.keyChord(keys: ["j", "j"]))
        XCTAssertFalse(tap.isArmed)
    }

    func testATapHoldKeyArmsTheTapAndSwitchingItOffDisarms() throws {
        start()
        cmdHeld()
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(try state().settings.tapHold.map(\.key), ["a"])
        save(KeyPressSettings())
        XCTAssertFalse(tap.isArmed)
        XCTAssertNil(h.store.loadModuleSettings(id: "keyboard").options[KeyPressSettings.optionKey], "the defaults leave no option")
    }

    func testAKeyRemapOfTheKeyKeepsItOffAndSaysSo() throws {
        start()
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x04, toUsage: 0x05)]), from: .ui), .ok)
        cmdHeld()
        XCTAssertFalse(tap.isArmed)
        XCTAssertEqual(try state().problems, [KeyPressSettings.Problem(key: "a", reason: .keyRemapped)])
    }

    func testHyperKeyAsATapHoldKeyIsOff() throws {
        start()
        XCTAssertEqual(h.engine.execute(.saveHyperSuper(settings: HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13))), from: .ui), .ok)
        cmdHeld(KeyPressSettings(tapHold: [TapHoldKey(key: "keycode:105", modifiers: [.cmd])]))
        XCTAssertEqual(try state().problems.map(\.reason), [.usedByHyperOrSuper])
    }

    func testOnlyTheAppsWindowsMayReadOrChangeThem() {
        start()
        for command in [Command.getKeyPresses, .saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])]))] {
            guard case .denied = h.engine.execute(command, from: .url) else { return XCTFail("\(command) from a link") }
            guard case .denied = h.engine.execute(command, from: .http) else { return XCTFail("\(command) over http") }
        }
        XCTAssertEqual(Command.getKeyPresses.risk, .read)
        XCTAssertEqual(Command.saveKeyPresses(settings: KeyPressSettings()).risk, .modify)
        XCTAssertFalse(tap.isArmed)
    }

    func testASaveOverAFileEditedMeanwhileIsRefused() throws {
        start()
        cmdHeld()
        let url = h.store.modulesDirectory.appendingPathComponent("keyboard.json")
        var settings = h.store.loadModuleSettings(id: "keyboard")
        settings.options["note"] = "edited outside"
        try JSONEncoder().encode(settings).write(to: url)
        let before = try Data(contentsOf: url)
        guard case .failed = h.engine.execute(.saveKeyPresses(settings: KeyPressSettings()), from: .ui) else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    // MARK: - Keys together and double presses run rules

    func testAChordRunsItsRuleAndTypesNothing() {
        start()
        let rule = addRule(.chord("j", "k"))
        let t = now()
        XCTAssertEqual(tap.deliver(.down(j, at: t)), .swallow)
        let ran = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertEqual(tap.deliver(.down(k, at: t + 0.02)), .swallow)
        wait(for: [ran], timeout: 2)
        XCTAssertEqual(tap.deliver(.up(j, at: t + 0.1)), .swallow)
        XCTAssertEqual(tap.deliver(.up(k, at: t + 0.11)), .swallow)
        XCTAssertEqual(poster.codes, [])
        _ = rule
    }

    func testTheSameKeysTypedOneAfterTheOtherStayLetters() {
        start()
        addRule(.chord("j", "k"))
        let t = now()
        XCTAssertEqual(tap.deliver(.down(j, at: t)), .swallow)
        XCTAssertEqual(tap.deliver(.up(j, at: t + 0.02)), .replace([.down(j, at: t), .up(j, at: t + 0.02)]), "j let go first: typed, nothing lost")
        XCTAssertEqual(h.handler.take(), [])
    }

    func testTheChordWindowIsASetting() throws {
        start()
        addRule(.chord("j", "k"))
        save(KeyPressSettings(chordWindow: 0.15))
        let t = now()
        XCTAssertEqual(tap.deliver(.down(j, at: t)), .swallow)
        let ran = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertEqual(tap.deliver(.down(k, at: t + 0.1)), .swallow)
        wait(for: [ran], timeout: 2)
    }

    /// What the section Keyboard Shortcuts marks (#113): a key a double press or keys together hold back is typed late as Dexterity's
    /// own event, and the tap asks no shortcut rule about its own events. The real tap and arbiter; nothing is posted.
    func testAKeyHeldBackNeverReachesTheShortcutRules() {
        let f5: UInt16 = 96
        for (held, trigger) in [("double press", Trigger.doublePress("f5")), ("keys together", .chord("f5", "k"))] {
            let settings = KeyPressSettings()
            var arbiter = KeyArbiter(recognizers: settings.recognizers(triggers: [trigger.matchKey]))
            arbiter.canFire = { _ in true }
            let tap = KeyEventTap()
            var asked: [KeyCombo] = []
            tap.onKey = { asked.append($0); return true }
            tap.onKeyEvent = { arbiter.handle($0, canWait: true) }
            var typed: [KeyEvent] = []
            tap.replacementPoster = { _, events in typed += events }
            func press(down: Bool) -> Bool {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(f5), keyDown: down)!
                return tap.handle(type: down ? .keyDown : .keyUp, event: event) == nil
            }
            XCTAssertTrue(press(down: true), "\(held): held back")
            _ = press(down: false)
            typed += arbiter.timeUp(now: 1e12)
            XCTAssertEqual(typed.map(\.code), [f5, f5], "\(held): typed late")
            for event in typed {
                let own = event.makeCGEvent()!
                XCTAssertNotNil(tap.handle(type: event.kind == .up ? .keyUp : .keyDown, event: own), "\(held): it reaches the app")
            }
            XCTAssertEqual(asked, [], "\(held): the shortcut rule on this key was never asked")
        }
    }

    func testARuleOfAnotherAppLeavesTheKeysAlone() {
        start()
        addRule(.chord("j", "k"), only: ["some.other.app"])
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(tap.deliver(.down(j, at: now())), .pass, "not waiting: the rule would not run in this app")
        XCTAssertEqual(tap.deliver(.down(k, at: now())), .pass)
        XCTAssertEqual(h.handler.take(), [])
        // And in the app it is for, the keys wait.
        h.engine.frontApp.bundleID.set("some.other.app")
        XCTAssertEqual(tap.deliver(.up(j, at: now())), .pass, "the up of a key that went on goes on")
        XCTAssertEqual(tap.deliver(.up(k, at: now())), .pass)
        XCTAssertEqual(tap.deliver(.down(j, at: now())), .swallow)
    }

    func testPausedTheKeysGoOn() {
        start()
        addRule(.chord("j", "k"))
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(tap.deliver(.down(j, at: now())), .pass)
    }

    func testADoublePressOfAKeyRunsItsRuleAndATimerTypesASingleOne() {
        start()
        addRule(.doublePress("escape"))
        let t = now()
        XCTAssertEqual(tap.deliver(.down(escape, at: t)), .swallow)
        XCTAssertEqual(tap.deliver(.up(escape, at: t + 0.04)), .swallow)
        // A single press: the timer types it, in order, on the input thread, when the window is over.
        let done = expectation(description: "typed")
        DispatchQueue.global().async {
            while self.poster.codes.count < 2 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(poster.codes, ["53d", "53u"])
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"])
        XCTAssertEqual(h.handler.take(), [])
    }

    func testTwoPressesRunTheRule() {
        start()
        addRule(.doublePress("escape"))
        let t = now()
        XCTAssertEqual(tap.deliver(.down(escape, at: t)), .swallow)
        XCTAssertEqual(tap.deliver(.up(escape, at: t + 0.04)), .swallow)
        let ran = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertEqual(tap.deliver(.down(escape, at: t + 0.1)), .swallow)
        wait(for: [ran], timeout: 2)
        XCTAssertEqual(tap.deliver(.up(escape, at: t + 0.14)), .swallow)
        XCTAssertEqual(poster.codes, [])
    }

    private func modifierChange(_ code: UInt16, down: Bool, _ time: TimeInterval) -> KeyEvent {
        KeyEvent(code: code, kind: .flagsChanged, flags: down ? (KeyFlags.flags(forModifierCode: code) ?? []) : [], time: time)
    }

    func testTwoCommandsRunTheirRuleAndCommandIsNeverHeldBack() {
        start()
        addRule(.doublePress("command"))
        XCTAssertTrue(tap.isArmed)
        let t = now()
        XCTAssertEqual(tap.deliver(modifierChange(command, down: true, t)), .pass)
        XCTAssertEqual(tap.deliver(modifierChange(command, down: false, t + 0.05)), .pass)
        XCTAssertEqual(tap.deliver(modifierChange(command, down: true, t + 0.12)), .pass)
        let ran = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertEqual(tap.deliver(modifierChange(command, down: false, t + 0.17)), .pass, "every change goes on as typed")
        wait(for: [ran], timeout: 2)
        XCTAssertEqual(poster.codes, [])
    }

    func testADoublePressOfCommandWhilePausedRunsNothing() {
        start()
        addRule(.doublePress("command"))
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        let t = now()
        for (index, down) in [true, false, true, false].enumerated() {
            XCTAssertEqual(tap.deliver(modifierChange(command, down: down, t + Double(index) * 0.04)), .pass)
        }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(h.handler.take(), [])
    }

    // MARK: - Tap-hold

    func testATapTypesTheKeyAndAHoldWithAnotherKeyIsTheModifier() {
        start()
        cmdHeld()
        // A tap.
        let t = now()
        XCTAssertEqual(tap.deliver(.down(a, at: t)), .swallow)
        XCTAssertEqual(tap.deliver(.up(a, at: t + 0.05)), .replace([.down(a, at: t), .up(a, at: t + 0.05)]))
        // A hold.
        holdA()
        guard case .replace(let ups)? = tap.deliver(.up(a, at: now())) else { return XCTFail() }
        XCTAssertEqual(ups.map(\.code), [command])
        XCTAssertEqual(poster.codes, [], "inside the tap's callback nothing goes through the poster")
    }

    func testAKeyHeldAloneIsTheModifierFromTheTimer() {
        start()
        cmdHeld(KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])], holdTime: 0.1))
        XCTAssertEqual(tap.deliver(.down(a, at: now())), .swallow)
        let done = expectation(description: "held")
        DispatchQueue.global().async {
            while self.poster.codes.count < 1 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(poster.codes, ["55d"])
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"])
        XCTAssertEqual(tap.deliver(.down(a, at: now(), isRepeat: true)), .swallow, "the key's repeats are stopped")
        guard case .replace(let ups)? = tap.deliver(.up(a, at: now())) else { return XCTFail() }
        XCTAssertEqual(ups.map(\.code), [command], "and a long hold types nothing")
    }

    // MARK: - Every way out leaves nothing down

    func testTheModuleStoppingLetsGo() {
        start()
        cmdHeld()
        holdA()
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        assertLetGo("module off")
        XCTAssertFalse(tap.isArmed)
    }

    func testChangingTheSettingsLetsGo() {
        start()
        cmdHeld()
        holdA()
        save(KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd]), TapHoldKey(key: "s", modifiers: [.opt])]))
        assertLetGo("a different armed set")
    }

    func testSwitchingTheKeyOffLetsGo() {
        start()
        cmdHeld()
        holdA()
        save(KeyPressSettings())
        assertLetGo("tap-hold off")
    }

    func testDeletingARuleThatChangesTheArmedSetLetsGoOfAWaitingChord() {
        start()
        cmdHeld()
        let rule = addRule(.chord("j", "k"))
        holdA()
        guard case .passAfter(let events, _)? = tap.deliver(.down(j, at: now())) else { return XCTFail("⌘J is a shortcut: no chord waits for it") }
        XCTAssertEqual(events, [], "j goes on at once with ⌘")
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        assertLetGo("the armed set changed")
        XCTAssertEqual(tap.deliver(.up(j, at: now())), .pass, "no fate outlives an end: j never reaches the world later")
    }

    func testAChordKeyThatWaitsIsForgottenWhenTheRuleIsDeleted() {
        start()
        let rule = addRule(.chord("j", "k"))
        XCTAssertEqual(tap.deliver(.down(j, at: now())), .swallow, "j waits for k")
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes, [], "never typed later")
    }

    func testPauseEnds() {
        start()
        cmdHeld()
        holdA()
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        assertLetGo("pause")
    }

    func testSleepDisplaySleepAndSessionSwitchEnd() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            tearDown()
            tap = ArmedFakeKeyTap()
            poster = FakeKeyPoster()
            start()
            cmdHeld()
            holdA()
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            h.engine.inputThread.performSync {}
            assertLetGo(name.rawValue)
        }
    }

    func testSecureInputTurningOnEnds() {
        start()
        cmdHeld()
        holdA()
        secure.set(true)
        let done = expectation(description: "ended")
        DispatchQueue.global().async {
            while self.poster.codes.count < 1 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        assertLetGo("Secure Input")
    }

    func testSecureInputEndsAWaitingKeyToo() {
        start()
        cmdHeld()
        XCTAssertEqual(tap.deliver(.down(a, at: now())), .swallow)
        secure.set(true)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(poster.codes, [], "a waiting key is forgotten, never typed later")
        XCTAssertEqual(tap.deliver(.up(a, at: now())), .pass, "its up goes on as typed")
    }

    func testMacOSDisablingTheTapEnds() {
        start()
        cmdHeld()
        holdA()
        tap.disable()
        assertLetGo("tap disabled")
    }

    func testQuitEnds() {
        start()
        cmdHeld()
        holdA()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["55u"], "up before stop returns")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes, ["55u"])
    }

    func testKeysThatMayNotWaitEndItInOrderWithTheEvent() {
        start()
        cmdHeld()
        holdA()
        // Dexterity's own window comes to the front: nothing may be held for the user there.
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        let decision = tap.deliver(.down(j, at: now()))
        guard case .replace(let events)? = decision else { return XCTFail("\(String(describing: decision))") }
        XCTAssertEqual(events.map(\.code), [command, j], "Command first, then the key as typed")
        XCTAssertEqual(events.last?.flags.intersection([.command]), [], "without the modifier that was let go")
        XCTAssertEqual(poster.codes, [], "through the tap, in order with the event")
    }

    func testAWaitingChordKeyIsNotTypedWhenKeysMayNotWaitAnyMore() {
        start()
        addRule(.chord("j", "k"))
        XCTAssertEqual(tap.deliver(.down(j, at: now())), .swallow)
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertEqual(tap.deliver(.down(k, at: now())), .pass, "k goes on as typed; j, which waited, is forgotten")
        XCTAssertEqual(h.handler.take(), [])
    }

    func testEndingTwiceLetsGoOnce() {
        start()
        cmdHeld()
        holdA()
        tap.disable()
        tap.disable()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["55u"])
    }

    // MARK: - One snapshot decides and runs (ADR-0051 point 2)

    func testTheQuestionAndTheRunAreAnsweredFromOneSnapshotPerEvent() {
        // Each event (and each timer tick) takes one snapshot; the arbiter's "can a rule run this?" and the engine's running of the
        // trigger both come from it, never from a second look at the world.
        final class Log {
            var made = 0
            var asked: [Int] = []
            var fired: [(session: Int, trigger: Trigger)] = []
        }
        let log = Log()
        let input = InputThread()
        input.startAndWait()
        defer { input.cancel() }
        var environment = KeyEngine.Environment(mayWait: { true }, secureInputIsOn: { false }, now: KeyTest.now)
        environment.triggerSession = {
            log.made += 1
            let id = log.made
            return KeyEngine.KeyTriggerSession(canFire: { _ in log.asked.append(id); return true },
                                               fire: { log.fired.append((id, $0)) })
        }
        let engine = KeyEngine(poster: poster, environment: environment)
        let chord = Trigger.chord("j", "k")
        input.performSync {
            engine.configure([ChordRecognizer(first: self.j, second: self.k, window: 0.05, trigger: chord)])
            let t = KeyTest.now()
            _ = engine.handle(.down(self.j, at: t))
            _ = engine.handle(.down(self.k, at: t + 0.01))
        }
        XCTAssertEqual(log.made, 2, "one snapshot for each event")
        XCTAssertEqual(log.fired.count, 1)
        XCTAssertEqual(log.fired.first?.session, 2, "run from the snapshot of the event that matched")
        XCTAssertEqual(log.fired.first?.trigger, chord)
        XCTAssertTrue(log.asked.contains(2), "and that snapshot was the one asked")
        XCTAssertEqual(poster.codes, [])
    }

    func testAKeyIsNotTakenForARuleThatCannotRunUnderTheSnapshot() {
        let input = InputThread()
        input.startAndWait()
        defer { input.cancel() }
        var environment = KeyEngine.Environment(mayWait: { true }, secureInputIsOn: { false }, now: KeyTest.now)
        environment.triggerSession = { KeyEngine.KeyTriggerSession(canFire: { _ in false }, fire: { _ in XCTFail("ran a rule that could not run") }) }
        let engine = KeyEngine(poster: poster, environment: environment)
        input.performSync {
            engine.configure([ChordRecognizer(first: self.j, second: self.k, window: 0.05, trigger: .chord("j", "k"))])
            XCTAssertEqual(engine.handle(.down(self.j, at: KeyTest.now())), .pass, "goes on as typed, at once")
            XCTAssertEqual(engine.handle(.down(self.k, at: KeyTest.now())), .pass)
        }
    }

    func testNoSnapshotOutlivesTheCallThatTookIt() {
        // The arbiter's canFire holds the snapshot of the event (the rules, the app in front, the approvals); it is let go as soon as
        // the event is decided, and every end lets go too.
        final class Snapshot {}
        weak var seen: Snapshot?
        let input = InputThread()
        input.startAndWait()
        defer { input.cancel() }
        var environment = KeyEngine.Environment(mayWait: { true }, secureInputIsOn: { false }, now: KeyTest.now)
        environment.triggerSession = {
            let snapshot = Snapshot()
            seen = snapshot
            return KeyEngine.KeyTriggerSession(canFire: { _ in _ = snapshot; return true }, fire: { _ in })
        }
        let engine = KeyEngine(poster: poster, environment: environment)
        input.performSync {
            engine.configure([ChordRecognizer(first: self.j, second: self.k, window: 0.05, trigger: .chord("j", "k"))])
            _ = engine.handle(.down(self.j, at: KeyTest.now()))
        }
        XCTAssertNil(seen, "the snapshot of the event is gone when the event is decided")
        input.performSync {
            _ = engine.handle(.up(self.j, at: KeyTest.now()))
            engine.endAll()
            engine.close()
        }
        XCTAssertNil(seen)
    }

    func testPauseEndsAHoldThatPostedNothing() {
        // The user's Shift is already down: the tap-hold Shift puts nothing down, yet it carries ⇧ until F comes up. Keys may not wait
        // any more (Pause): it ends at once, and the next key goes on as typed, without the carried flags.
        let mayWait = Atomic(true)
        let input = InputThread()
        input.startAndWait()
        defer { input.cancel() }
        let shift = KeyFlags.flags(forModifierCode: 56)!
        let engine = KeyEngine(poster: poster, environment: KeyEngine.Environment(mayWait: { mayWait.value }, secureInputIsOn: { false }, now: KeyTest.now))
        input.performSync {
            engine.configure([TapHoldRecognizer(code: 3, modifiers: [.shift], holdTime: 0.2, decision: .onRelease)])
            let t = KeyTest.now()
            _ = engine.handle(.down(3, at: t, flags: shift))
            _ = engine.handle(.down(self.a, at: t + 0.01, flags: shift))
            _ = engine.handle(.up(self.a, at: t + 0.02, flags: shift))
        }
        XCTAssertFalse(input.performSync { engine.isIdle }, "it carries")
        mayWait.set(false)
        let decision = input.performSync { engine.handle(.down(self.s, at: KeyTest.now(), flags: shift)) }
        if case .passAfter = decision { XCTFail("still carrying after Pause: \(decision)") }
        XCTAssertTrue(input.performSync { engine.isIdle })
    }

    // MARK: - Privacy (ADR-0015)

    func testNothingOfItLogsOrPrintsAnything() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Keyboard/KeyPresses.swift", "Sources/DexterityCore/Keyboard/TapHold.swift",
                     "Sources/DexterityCore/Keyboard/KeyPressSettings.swift", "Sources/DexterityCore/Keyboard/KeyPressTriggers.swift"] {
            let source = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
                XCTAssertNil(source.range(of: word), "\(file) must not use \(word): keys are never logged")
            }
        }
    }
}
