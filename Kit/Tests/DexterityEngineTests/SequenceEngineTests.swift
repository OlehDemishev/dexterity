import XCTest
import DexterityCore
@testable import DexterityEngine

/// Leader sequences with the keyboard module and the engine (#107, ADR-0052 part 2): what is armed, what runs a rule, the hint that
/// is published, and one test for every way the leader mode can end: each must leave the mode, close the hint, type nothing and
/// leave nothing down. A fake tap, a fake poster: no real key is ever posted. Key codes are the keyboard's (105 F13, 37 L, 15 R,
/// 53 Escape, 0 A).
final class SequenceEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private var poster = FakeKeyPoster()
    private let secure = Atomic(false)
    private var module: KeyboardModule!
    private var rulesMade = 0
    private let front = "test.front"
    private let f13: UInt16 = 105, l: UInt16 = 37, r: UInt16 = 15, escape: UInt16 = 53, a: UInt16 = 0
    private var hints = HintLog()

    /// Every hint state that reached main, in order.
    final class HintLog: @unchecked Sendable {
        private let lock = NSLock()
        private var states: [SequenceHintState] = []
        func add(_ state: SequenceHintState) { lock.lock(); states.append(state); lock.unlock() }
        var all: [SequenceHintState] { lock.lock(); defer { lock.unlock() }; return states }
        var last: SequenceHintContent? { all.last?.content }
    }

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(watchInterval: TimeInterval = 0.02, clock: @escaping () -> TimeInterval = KeyTest.now) {
        let secure = self.secure
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster,
                                secureInputIsOn: { secure.value }, now: clock, watchInterval: watchInterval,
                                modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags })
        poster.keyboard = tap.keyboard
        h = EngineHarness(keyboardModule: module)
        hints = HintLog()
        let log = hints
        h.engine.onSequenceHint = { log.add($0) }
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
    }

    private func now() -> TimeInterval { KeyTest.now() }

    @discardableResult
    private func addRule(_ keys: [String], leader: String = "f13", name: String? = nil, only: [String]? = nil,
                         file: StaticString = #filePath, line: UInt = #line) -> Rule {
        rulesMade += 1
        let rule = Rule(name: name ?? "Rule \(rulesMade)", trigger: .sequence(leader: KeyCombo(key: leader, modifiers: []), keys: keys),
                        onlyInApps: only, actions: [.hideFrontApp])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
        return rule
    }

    /// Waits (pumping the main run loop, where hints arrive) until `condition` holds.
    private func settle(_ what: String, timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    private func isOpen() -> Bool { hints.last?.isOpen == true }

    /// The leader is down and up, the mode is on, the hint is open.
    private func enter(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow, "the leader is taken", file: file, line: line)
        settle("hint opened", file: file, line: line) { isOpen() }
    }

    /// An end: the mode is off, the hint closed, nothing was typed or held, and the leader's up (if it was still to come) is swallowed.
    private func assertEnded(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        settle("\(what): hint closed", file: file, line: line) { hints.last == .closed }
        XCTAssertEqual(poster.codes, [], "\(what): nothing posted", file: file, line: line)
        XCTAssertEqual(h.handler.take(), [], "\(what): no rule ran", file: file, line: line)
        let generations = hints.all.map(\.generation)
        XCTAssertEqual(generations, generations.sorted(), "\(what): generations only grow", file: file, line: line)
        XCTAssertEqual(Set(generations).count, generations.count, file: file, line: line)
    }

    // MARK: - What is armed

    func testWithNoSequenceNothingIsArmed() {
        start()
        XCTAssertFalse(tap.isArmed, "the tap stays on the key-down-only path")
    }

    func testASequenceRuleArmsAndDeletingItDisarms() {
        start()
        let rule = addRule(["l"])
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        XCTAssertFalse(tap.isArmed)
    }

    func testARuleOfAnotherAppLeavesTheLeaderAlone() {
        start()
        addRule(["l"], only: ["some.other.app"])
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .pass, "no sequence can run here: the leader is typed")
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .pass)
        XCTAssertEqual(hints.all, [])
        h.engine.frontApp.bundleID.set("some.other.app")
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow)
    }

    // MARK: - What runs and what is shown

    func testASequenceRunsItsRuleTypesNothingAndShowsRuleNames() {
        start()
        addRule(["l"], name: "Hide it")
        addRule(["r", "l"], name: "Deeper")
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow)
        settle("hint opened") { isOpen() }
        guard case .open(_, let typed, let rows, let more)? = hints.last else { return XCTFail("\(String(describing: hints.last))") }
        XCTAssertEqual(typed, [])
        XCTAssertEqual(more, 0)
        XCTAssertEqual(Set(rows.compactMap(\.name)), ["Hide it"], "a rule's name; the deeper one shows as keys that follow")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .swallow, "the leader's up is swallowed too")
        let ran = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .swallow)
        wait(for: [ran], timeout: 2)
        XCTAssertEqual(tap.deliver(.up(l, at: now())), .swallow, "the up of a key the mode took is swallowed after the end")
        settle("hint closed") { hints.last == .closed }
        XCTAssertEqual(poster.codes, [])
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .pass, "typing is back")
    }

    func testAKeyThatMatchesNothingEndsItTypesNothingAndTheHintNeverNamesIt() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(tap.deliver(.down(a, at: now())), .swallow)
        settle("a neutral notice, then closed") { hints.all.contains { $0.content == .noMatch } }
        XCTAssertEqual(tap.deliver(.up(a, at: now())), .swallow)
        XCTAssertEqual(poster.codes, [])
        for state in hints.all {
            if case .open(let leader, let typed, let rows, _) = state.content {
                XCTAssertFalse(([leader] + typed + rows.flatMap { [$0.key, $0.name ?? ""] }).contains("A"), "the key that missed is never shown")
            }
        }
        XCTAssertEqual(tap.deliver(.down(a, at: now())), .pass)
    }

    func testEscapeLeavesAndTypesNothing() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(tap.deliver(.down(escape, at: now())), .swallow, "Escape is for the mode, not for the app in front")
        assertEnded("Escape")
        XCTAssertEqual(tap.deliver(.up(escape, at: now())), .swallow)
    }

    func testTheTimerEndsAKeyThatNeverComes() {
        start()
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(sequenceTimeout: 0.5)), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        addRule(["l"])
        enter()
        settle("closed by the timer", timeout: 3) { hints.last == .closed }
        XCTAssertEqual(poster.codes, [])
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .swallow, "the leader's up, swallowed after the end")
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .pass)
    }

    func testTheFrontAppChangingToOneWithoutTheSequenceEndsIt() {
        start()
        addRule(["l"], only: [front])
        enter()
        h.engine.frontApp.bundleID.set("some.other.app")
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .pass, "no sequence can match here: the key goes on as typed")
        assertEnded("front app changed")
    }

    func testDeletingTheRuleEndsIt() {
        start()
        let rule = addRule(["l"])
        enter()
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        assertEnded("rules reloaded")
    }

    // MARK: - Review round 2 (#128)

    func testTheHintShowsTheNameOfTheRuleThatWouldRunNowWhenTheFrontAppChanges() {
        start()
        addRule(["l"], name: "Safari rule", only: [front])
        addRule(["l"], name: "Terminal rule", only: ["test.other"])
        enter()
        func names() -> [String] {
            if case .open(_, _, let rows, _)? = hints.last { return rows.compactMap(\.name) }
            return []
        }
        settle("the first rule's name") { names() == ["Safari rule"] }
        h.engine.frontApp.bundleID.set("test.other")
        settle("the other rule's name, though the keys that can follow are the same") { names() == ["Terminal rule"] }
    }

    func testEveryEndAlsoClosesTheNoMatchNotice() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(tap.deliver(.down(a, at: now())), .swallow)
        settle("the notice") { hints.all.contains { $0.content == .noMatch } }
        XCTAssertEqual(hints.last, .noMatch, "the notice stays until the panel closes itself or an end comes")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        settle("closed by the end") { hints.last == .closed }
    }

    func testAnEndFoundByAKeyCountsAsAnEndWithWorkEvenWithNothingHeld() {
        start(watchInterval: 30)
        addRule(["l"])
        enter()
        XCTAssertEqual(module.keyEndsWithWork, 0)
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .pass)
        XCTAssertEqual(module.keyEndsWithWork, 1, "the key ended the mode before the watch could")
        assertEnded("found by a key")
    }

    func testTheTimerNeverRunsAwayAfterTheModeEnded() {
        start(watchInterval: 0.25)
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(sequenceTimeout: 0.5)), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        addRule(["l"])
        enter()
        settle("closed by the timer", timeout: 3) { hints.last == .closed }
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertLessThan(module.keyTimerFires, 30, "a timer that fires again and again at the same time is a busy loop")
    }

    func testACombinationAShortcutRuleUsesIsNotTakenForALeaderWhereThatShortcutRuns() {
        start()
        addRule(["l"])
        let shortcut = Rule(name: "Shortcut", trigger: .keyboardShortcut(combo: KeyCombo(key: "f13", modifiers: [])), onlyInApps: ["test.other"], actions: [.hideFrontApp])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: shortcut), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        // The shortcut is for another app: here the key is the leader.
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow)
        settle("hint opened") { isOpen() }
        _ = tap.deliver(.up(f13, at: now()))
        _ = h.engine.execute(.setPaused(paused: true), from: .ui); _ = h.engine.execute(.setPaused(paused: false), from: .ui)
        h.engine.inputThread.performSync {}
        settle("closed") { hints.last == .closed }
        // In the app the shortcut is for, the shortcut keeps its key.
        h.engine.frontApp.bundleID.set("test.other")
        let before = hints.all.count
        XCTAssertNotEqual(tap.deliver(.down(f13, at: now())), .swallow, "not taken for a leader")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(hints.all.count, before, "no hint")
    }

    // MARK: - The session asks the approval gate too

    func testASequenceRuleThatWaitsForAnApprovalStartsNoMode() {
        start()
        let rule = Rule(name: "Waits", trigger: .sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]), actions: [.runShell(command: "echo")])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .cli), .ok, "saved from outside: it waits")
        h.engine.frontApp.bundleID.set(front)
        XCTAssertFalse(tap.isArmed, "a waiting rule arms nothing: the leader is typed")
        XCTAssertNil(tap.deliver(.down(f13, at: now())))
        XCTAssertEqual(hints.all, [])
    }

    func testAnApprovalTakenAwayEndsTheModeEvenBeforeTheIndexIsRebuilt() {
        start()
        let rule = Rule(name: "Runs", trigger: .sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]), actions: [.runShell(command: "echo")])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok, "saved by the user: approved")
        h.engine.frontApp.bundleID.set(front)
        enter()
        // The gate changes first, the index follows a moment later: in between the session must already say no.
        h.engine.gate.set(ApprovalGate())
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .pass, "no rule can run any more: the key is typed, the mode is over")
        XCTAssertEqual(h.handler.take(), [], "and nothing ran")
    }

    func testAPlainLeaderThatIsTheKeyOfHyperTapHoldOrALayerStartsNoMode() throws {
        for which in 0..<3 {
            if h != nil { tearDown() }
            tap = ArmedFakeKeyTap()
            poster = FakeKeyPoster()
            start()
            switch which {
            case 0: XCTAssertEqual(h.engine.execute(.saveHyperSuper(settings: HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13))), from: .ui), .ok)
            case 1: XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "f13", modifiers: [.cmd])])), from: .ui), .ok)
            default:
                XCTAssertEqual(h.engine.execute(.saveLayers(settings: LayerSettings(layers: [Layer(key: "f13", remaps: [LayerRemap(from: "h", to: "left")])])), from: .ui), .ok)
            }
            h.engine.frontApp.bundleID.set(front)
            addRule(["l"])
            _ = tap.deliver(.down(f13, at: now()))
            Thread.sleep(forTimeInterval: 0.1)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(hints.all, [], "the key belongs to Hyper, tap-hold or a layer (case \(which)): no mode, no hint")
            guard case .keyPresses(let state) = h.engine.execute(.getKeyPresses, from: .ui) else { return XCTFail() }
            XCTAssertEqual(state.sequenceProblems.count, 1, "and Settings says why (case \(which))")
        }
    }

    // MARK: - Every end

    func testTheModuleStoppingEnds() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        assertEnded("module off")
        XCTAssertFalse(tap.isArmed)
    }

    func testPauseEnds() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        assertEnded("pause")
    }

    func testSleepDisplaySleepAndSessionSwitchEnd() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            if h != nil { tearDown() }
            tap = ArmedFakeKeyTap()
            poster = FakeKeyPoster()
            start()
            addRule(["l"])
            enter()
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            h.engine.inputThread.performSync {}
            assertEnded(name.rawValue)
        }
    }

    func testSecureInputTurningOnEnds() {
        start()
        addRule(["l"])
        enter()
        secure.set(true)
        assertEnded("Secure Input")
    }

    func testMacOSDisablingTheTapEnds() {
        start()
        addRule(["l"])
        enter()
        tap.disable()
        assertEnded("tap disabled")
    }

    func testKeysThatMayNotWaitEndItAndTheKeyGoesOnAsTyped() {
        start()
        addRule(["l"])
        enter()
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .pass, "Dexterity's own window: no sequence, the key is typed")
        assertEnded("keys may not wait")
    }

    func testSettingsChangeEnds() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(sequenceTimeout: 3)), from: .ui), .ok)
        assertEnded("settings change")
    }

    func testQuitEnds() {
        start()
        addRule(["l"])
        enter()
        h.engine.stop()
        assertEnded("quit")
    }

    // MARK: - Repeats after an end (ADR-0052: an end types nothing, not even a held key's auto-repeat)

    /// The leader key is still held when the end comes: its repeats do not start typing, its up goes on as typed (as ever).
    private func assertRepeatsStaySwallowed(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        settle("\(what): hint closed", file: file, line: line) { hints.last == .closed }
        XCTAssertEqual(tap.deliver(.down(f13, at: now(), isRepeat: true)), .swallow, "\(what): the held leader does not type", file: file, line: line)
        XCTAssertEqual(tap.deliver(.down(f13, at: now(), isRepeat: true)), .swallow, file: file, line: line)
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .pass, "\(what): its up goes on as typed", file: file, line: line)
        XCTAssertEqual(tap.deliver(.down(f13, at: now(), isRepeat: true)), .pass, "\(what): nothing is held back after the up", file: file, line: line)
    }

    func testAfterPauseTheRepeatsOfTheHeldLeaderDoNotType() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        assertRepeatsStaySwallowed("pause")
    }

    func testAfterSecureInputTheRepeatsOfTheHeldLeaderDoNotType() {
        start()
        addRule(["l"])
        enter()
        secure.set(true)
        assertEnded("Secure Input")
        secure.set(false)
        assertRepeatsStaySwallowed("Secure Input")
    }

    func testAfterAChangedArmedSetTheRepeatsOfTheHeldLeaderDoNotType() {
        start()
        addRule(["l"])
        enter()
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(sequenceTimeout: 3)), from: .ui), .ok)
        assertRepeatsStaySwallowed("settings change")
    }

    func testAfterAKeyOfTheModeAndAnEndTheRepeatsOfThatKeyDoNotType() {
        start()
        addRule(["l", "r"])
        enter()
        XCTAssertEqual(tap.deliver(.down(l, at: now())), .swallow, "the first key of two: the mode goes on")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        settle("closed") { hints.last == .closed }
        XCTAssertEqual(tap.deliver(.down(l, at: now(), isRepeat: true)), .swallow, "L is still held: it does not start typing")
        XCTAssertEqual(tap.deliver(.up(l, at: now())), .pass)
    }

    /// #129: the guard is for a key still held over a restart at once, not for one of a module switched off long ago.
    func testAGuardFromLongAgoDoesNotSwallowAKeyHeldWhenTheModuleStartsAgain() {
        let time = Atomic<TimeInterval>(1000)
        start(clock: { time.value })
        addRule(["l"])
        XCTAssertEqual(tap.deliver(.down(f13, at: time.value)), .swallow)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        time.set(1060)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        XCTAssertEqual(tap.deliver(.down(f13, at: time.value, isRepeat: true)), .pass)
    }

    func testEndingTwiceIsHarmless() {
        start()
        addRule(["l"])
        enter()
        tap.disable()
        tap.disable()
        h.engine.stop()
        assertEnded("ended twice")
    }

    // MARK: - Privacy (ADR-0015)

    func testNothingOfItLogsOrPrintsAnything() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Keyboard/KeySequences.swift", "Sources/DexterityCore/Keyboard/KeyArbiter.swift",
                     "Sources/DexterityEngine/Input/SequenceHintFeed.swift"] {
            let source = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
                XCTAssertNil(source.range(of: word), "\(file) must not use \(word): keys are never logged")
            }
        }
    }
}
