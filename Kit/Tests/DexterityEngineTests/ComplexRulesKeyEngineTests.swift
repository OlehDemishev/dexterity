import XCTest
import DexterityCore
@testable import DexterityEngine

/// Conditions at the key engine (#108, ADR-0053 points 3 and 4): a chord, a double press, a leader sequence and a shortcut that a leader
/// would meet, each with conditions that hold and that do not, flipped between two events. A fake tap, a fake poster: no real key is posted.
/// Key codes are the keyboard's (0 A, 38 J, 40 K, 105 F13, 37 L, 13 W, 53 Escape).
final class ComplexRulesKeyEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private var poster = FakeKeyPoster()
    private let secure = Atomic(false)
    private var module: KeyboardModule!
    private var rulesMade = 0
    private var hints = SequenceEngineTests.HintLog()
    private let front = "test.front"
    private let a: UInt16 = 0, j: UInt16 = 38, k: UInt16 = 40, f13: UInt16 = 105, l: UInt16 = 37, w: UInt16 = 13
    private let nav = "navigation"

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
        hints = SequenceEngineTests.HintLog()
        let log = hints
        h.engine.onSequenceHint = { log.add($0) }
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
    }

    private func now() -> TimeInterval { KeyTest.now() }

    @discardableResult
    private func addRule(_ trigger: Trigger, name: String? = nil, actions: [Action] = [.hideFrontApp], conditions: [RuleCondition] = [],
                         file: StaticString = #filePath, line: UInt = #line) -> Rule {
        rulesMade += 1
        let rule = Rule(name: name ?? "Rule \(rulesMade)", trigger: trigger, actions: actions, conditions: conditions)
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
        return rule
    }

    private func setNav(_ value: String) {
        h.engine.variables.apply([.setVariable(name: nav, value: value)])
    }

    private var whileNav: [RuleCondition] { [RuleCondition(variable: nav)] }

    private func settle(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    // MARK: - A chord

    func testAChordWhoseConditionsDoNotHoldTakesNoKeyAndMakesNoneWait() {
        start()
        addRule(.chord("j", "k"), conditions: whileNav)
        let t = now()
        XCTAssertEqual(tap.deliver(.down(j, at: t)), .pass, "typed at once: no rule exists for it now")
        XCTAssertEqual(tap.deliver(.down(k, at: t + 0.01)), .pass)
        XCTAssertEqual(tap.deliver(.up(j, at: t + 0.05)), .pass)
        XCTAssertEqual(tap.deliver(.up(k, at: t + 0.06)), .pass)
        XCTAssertEqual(h.handler.take(), [])
        XCTAssertEqual(poster.codes, [])
        // The same keys while the condition holds.
        setNav("on")
        let t2 = now()
        XCTAssertEqual(tap.deliver(.down(j, at: t2)), .swallow)
        let ran = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertEqual(tap.deliver(.down(k, at: t2 + 0.01)), .swallow)
        wait(for: [ran], timeout: 2)
    }

    func testAConditionThatFlipsBetweenTheTwoKeysOfAChordLeavesBothTyped() {
        start()
        addRule(.chord("j", "k"), conditions: whileNav)
        setNav("on")
        let t = now()
        XCTAssertEqual(tap.deliver(.down(j, at: t)), .swallow, "waits for k while the rule can run")
        setNav("off")
        // The mode is switched off meanwhile: j is not taken for a chord that can no longer run, and k is not either.
        guard let second = tap.deliver(.down(k, at: t + 0.01)) else { return XCTFail() }
        let typed: [KeyEvent]
        switch second {
        case .replace(let events): typed = events
        case .pass: typed = [.down(k, at: t + 0.01)]
        default: return XCTFail("\(second)")
        }
        XCTAssertTrue(typed.contains { $0.code == j && $0.isDown == true }, "j was typed: \(typed)")
        XCTAssertEqual(h.handler.take(), [], "no rule ran")
        XCTAssertEqual(tap.deliver(.up(j, at: t + 0.05)), .pass)
        XCTAssertEqual(tap.deliver(.up(k, at: t + 0.06)), .pass)
    }

    // MARK: - A double press

    func testADoublePressWhoseConditionsDoNotHoldWaitsForNothing() {
        start()
        addRule(.doublePress("a"), conditions: whileNav)
        let t = now()
        XCTAssertEqual(tap.deliver(.down(a, at: t)), .pass)
        XCTAssertEqual(tap.deliver(.up(a, at: t + 0.02)), .pass)
        XCTAssertEqual(tap.deliver(.down(a, at: t + 0.1)), .pass)
        XCTAssertEqual(tap.deliver(.up(a, at: t + 0.12)), .pass)
        XCTAssertEqual(h.handler.take(), [])
        setNav("on")
        let t2 = now()
        XCTAssertEqual(tap.deliver(.down(a, at: t2)), .swallow, "the first press waits for a second while the rule can run")
    }

    // MARK: - A leader sequence

    func testALeaderWhoseSequenceConditionsDoNotHoldIsTypedAndOpensNoHint() {
        start()
        addRule(.sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]), conditions: whileNav)
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .pass, "no sequence can run: the leader is typed")
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .pass)
        XCTAssertEqual(hints.all, [])
        setNav("on")
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow)
        settle("hint opened") { hints.last?.isOpen == true }
        // Switched off in the middle of the mode: the next key finds no rule and the mode ends, typing nothing.
        setNav("off")
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .swallow, "the leader's up is still swallowed")
        let d = tap.deliver(.down(l, at: now()))
        XCTAssertNotNil(d)
        XCTAssertEqual(h.handler.take(), [], "the rule did not run")
        XCTAssertEqual(poster.codes, [], "nothing typed that was not")
    }

    func testTheHintListsOnlyTheRulesThatExistNow() {
        start()
        addRule(.sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["w"]), name: "Always")
        addRule(.sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]), name: "Only in navigation", conditions: whileNav)
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow)
        settle("hint opened") { hints.last?.isOpen == true }
        guard case .open(_, _, let rows, _)? = hints.last else { return XCTFail() }
        XCTAssertEqual(rows.compactMap(\.name), ["Always"], "the rule whose conditions do not hold is not offered")
    }

    func testAShortcutWhoseConditionsDoNotHoldDoesNotTakeTheLeaderAway() {
        start()
        addRule(.keyboardShortcut(combo: KeyCombo(key: "f13", modifiers: [])), name: "Shortcut", conditions: whileNav)
        addRule(.sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]), name: "Sequence")
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .swallow, "the shortcut does not exist now, so the leader starts")
        settle("hint opened") { hints.last?.isOpen == true }
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .swallow)
        // Escape ends it; then with the condition holding the shortcut wins and the leader never starts.
        XCTAssertEqual(tap.deliver(.down(53, at: now())), .swallow)
        XCTAssertEqual(tap.deliver(.up(53, at: now())), .swallow)
        settle("closed") { hints.last == .closed }
        setNav("on")
        let before = hints.all.count
        XCTAssertEqual(tap.deliver(.down(f13, at: now())), .pass, "the shortcut rule decides it, not the leader")
        XCTAssertEqual(hints.all.count, before, "no mode, no hint")
        XCTAssertEqual(tap.deliver(.up(f13, at: now())), .pass)
    }
}
