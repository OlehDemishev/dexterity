import XCTest
@testable import DexterityCore

/// The cases the review of #110 asked for: a press that must not count although the watcher could think it does, what a waiting
/// rule shows of a layout switch, and the words that find the feature.
final class ModifierTapReviewTests: XCTestCase {
    private let right = ModifierTapKey.rightCommand

    private func watcher(_ key: ModifierTapKey = .rightCommand) -> ModifierTapWatcher {
        ModifierTapWatcher(key: key, limit: 0.3, trigger: .modifierTap(key: key))
    }

    private func change(_ code: UInt16, down: Bool, at time: TimeInterval, event: TimeInterval? = nil) -> KeyEvent {
        var key = KeyEvent(code: code, kind: .flagsChanged, flags: down ? KeyFlags.flags(forModifierCode: code)! : [], time: time)
        key.eventTime = event
        return key
    }

    // MARK: - A key held longer than the memory

    /// Hold W, tap D (macOS repeats only the newest key, so W sends nothing more), then tap Shift.
    private func shiftAfterHeldW(isStillDown: (UInt16) -> Bool) -> (fired: Bool, asked: [UInt16]) {
        var watcher = self.watcher(.leftShift)
        var asked: [UInt16] = []
        var fired = false
        for event in [KeyEvent.down(13, at: 1), .down(13, at: 1.5, isRepeat: true), .down(2, at: 1.6), .up(2, at: 1.7),
                      change(56, down: true, at: 4), change(56, down: false, at: 4.1)] {
            fired = watcher.see(event, dexterityHolds: false) { asked.append($0); return isStillDown($0) } != nil
        }
        return (fired, asked)
    }

    func testAKeyStillHeldThatNoLongerRepeatsIsNotForgotten() {
        var plain = watcher(.leftShift)
        var fired = false
        for event in [KeyEvent.down(13, at: 1), change(56, down: true, at: 4), change(56, down: false, at: 4.1)] {
            fired = plain.see(event, dexterityHolds: false) != nil
        }
        XCTAssertFalse(fired, "nobody said it is up")
        let held = shiftAfterHeldW { $0 == 13 }
        XCTAssertFalse(held.fired)
        XCTAssertEqual(held.asked, [13], "only the key that was never seen up, once")
        XCTAssertTrue(shiftAfterHeldW { _ in false }.fired, "its up was lost: the keyboard says it is not down")
    }

    /// Spoiling drops the press in progress only.
    func testSpoilingKeepsTheKeysThatAreDownAndTheDoublePresses() {
        var held = watcher()
        _ = held.see(.down(13, at: 1), dexterityHolds: false)
        held.spoil()
        _ = held.see(change(54, down: true, at: 1.1), dexterityHolds: false)
        XCTAssertNil(held.see(change(54, down: false, at: 1.2), dexterityHolds: false), "W is still down")

        var arbiter = KeyArbiter(watchers: [ModifierDoublePressWatcher(modifier: .cmd, window: 0.3, trigger: .doublePress("command"))],
                                 modifierTaps: [watcher()])
        arbiter.canFire = { _ in true }
        _ = arbiter.handle(change(54, down: true, at: 2), canWait: true)
        _ = arbiter.handle(change(54, down: false, at: 2.05), canWait: true)
        _ = arbiter.takeTriggers()
        arbiter.spoilModifierTaps()
        _ = arbiter.handle(change(54, down: true, at: 2.1), canWait: true)
        _ = arbiter.handle(change(54, down: false, at: 2.15), canWait: true)
        XCTAssertEqual(arbiter.takeTriggers(), [.doublePress("command")])
    }

    // MARK: - Events that reach the thread late

    func testAStalledThreadMakesNoQuickPress() {
        var watcher = self.watcher()
        _ = watcher.see(change(54, down: true, at: 10, event: 9.4), dexterityHolds: false)
        XCTAssertNil(watcher.see(change(54, down: false, at: 10.001, event: 10.0), dexterityHolds: false), "0.6 s, delivered at once")
        _ = watcher.see(change(54, down: true, at: 20.5, event: 20.0), dexterityHolds: false)
        XCTAssertEqual(watcher.see(change(54, down: false, at: 20.6, event: 20.1), dexterityHolds: false), 20.0,
                       "both equally late: the press counts from when it happened, so a click in between is seen")
        _ = watcher.see(change(54, down: true, at: 30.0, event: 30.0), dexterityHolds: false)
        XCTAssertNotNil(watcher.see(change(54, down: false, at: 30.15, event: 30.1), dexterityHolds: false), "ordinary jitter")
    }

    func testTheTimeAnEventCarriesIsReadInNanosecondsOrTicks() {
        let tick = 125.0 / 3.0
        let now = 70_000.0
        XCTAssertEqual(EventTimestamp.seconds(69_999_500_000_000, now: now, nanosecondsPerTick: tick)!, 69_999.5, accuracy: 1e-6)
        XCTAssertEqual(EventTimestamp.seconds(UInt64(69_999.5e9 / tick), now: now, nanosecondsPerTick: tick)!, 69_999.5, accuracy: 1e-3)
        XCTAssertNil(EventTimestamp.seconds(0, now: now, nanosecondsPerTick: tick), "made in code")
        XCTAssertNil(EventTimestamp.seconds(80_000_000_000_000, now: now, nanosecondsPerTick: tick), "in the future")
        XCTAssertEqual(EventTimestamp.seconds(99_000_000_000, now: 100, nanosecondsPerTick: tick)!, 99, accuracy: 1e-6,
                       "just after a boot both readings are in the past: the younger one")
    }

    // MARK: - While Dexterity holds something

    /// The holder key is down longer than the watcher's memory and the keyboard does not say it is down, so only what Dexterity
    /// holds can stop the press.
    private func rightCommandFires(_ recognizers: [any KeyRecognizer], holder: UInt16?, sequences: SequenceSet = .none,
                                   leader: UInt16? = nil) -> Bool {
        var arbiter = KeyArbiter()
        // Not the shortcut on the leader's key: where such a rule runs, no sequence starts.
        arbiter.canFire = { if case .keyboardShortcut = $0 { return false }; return true }
        arbiter.modifierTapMayFire = { _ in true }
        arbiter.modifierTapKeyIsDown = { _ in false }
        _ = arbiter.configure(recognizers, sequences: sequences, modifierTaps: [watcher()], flags: [])
        if let holder {
            _ = arbiter.handle(.down(holder, at: 1), canWait: true)
            _ = arbiter.timeUp(now: 2)
        }
        if let leader {
            _ = arbiter.handle(.down(leader, at: 3), canWait: true)
            _ = arbiter.handle(.up(leader, at: 3.1), canWait: true)
            XCTAssertTrue(arbiter.isInSequence, "the leader started it")
        }
        _ = arbiter.takeTriggers()
        _ = arbiter.handle(change(54, down: true, at: leader == nil ? 4 : 3.2), canWait: true)
        _ = arbiter.handle(change(54, down: false, at: leader == nil ? 4.1 : 3.3), canWait: true)
        return arbiter.takeTriggers().contains(.modifierTap(key: right))
    }

    /// The layer key is up again and the key it turned is still down: nothing holds, but a key of Dexterity's is down.
    func testNothingIsAloneWhileATurnedKeyIsStillDown() {
        var arbiter = KeyArbiter()
        arbiter.canFire = { _ in true }
        arbiter.modifierTapMayFire = { _ in true }
        arbiter.modifierTapKeyIsDown = { _ in false }
        _ = arbiter.configure([LayerRecognizer(code: 12, remaps: [13: LayerKey(code: 123)], tap: .nothing, holdTime: 0.2,
                                               decision: .onRelease)], modifierTaps: [watcher()], flags: [])
        _ = arbiter.handle(.down(12, at: 1), canWait: true)
        _ = arbiter.timeUp(now: 2)
        _ = arbiter.handle(.down(13, at: 2.1), canWait: true)
        _ = arbiter.handle(.up(12, at: 2.5), canWait: true)
        XCTAssertEqual(arbiter.heldCodes, [123], "the premise")
        _ = arbiter.handle(change(54, down: true, at: 5), canWait: true)
        _ = arbiter.handle(change(54, down: false, at: 5.1), canWait: true)
        XCTAssertEqual(arbiter.takeTriggers(), [])
    }

    func testNothingIsAloneWhileDexterityHoldsAKey() {
        XCTAssertTrue(rightCommandFires([], holder: nil), "the control")
        XCTAssertFalse(rightCommandFires([KeyTest.hyper(tap: .nothing)], holder: KeyTest.hyperKey), "Hyper")
        XCTAssertFalse(rightCommandFires([KeyTest.superKey(tap: .nothing)], holder: KeyTest.superKey), "Super")
        XCTAssertFalse(rightCommandFires([TapHoldRecognizer(code: 4, modifiers: [.shift], holdTime: 0.2, decision: .onRelease)], holder: 4),
                       "tap-hold")
        XCTAssertFalse(rightCommandFires([LayerRecognizer(code: 12, remaps: [13: LayerKey(code: 123)], tap: .nothing, holdTime: 0.2,
                                                          decision: .onRelease)], holder: 12), "a layer")
        let sequences = KeyPressSettings(sequenceTimeout: 2).sequenceSet(triggers: [
            Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: []), keys: ["keycode:21"]).canonical])
        XCTAssertFalse(rightCommandFires([], holder: nil, sequences: sequences, leader: 17), "a leader sequence")
    }

    // MARK: - What a waiting rule shows

    func testAWaitingRuleShowsWhereALayoutSwitchGoes() {
        func shown(_ target: KeyboardLayoutTarget) -> ApprovalDisplay.Item? {
            ApprovalDisplay.items(Rule(name: "x", trigger: .modifierTap(key: right),
                                       actions: [.runShell(command: "true"), .switchLayout(target: target)])).last
        }
        XCTAssertEqual(shown(.next)?.kind, .layout)
        XCTAssertEqual(shown(.next)?.text, Action.switchLayout(target: .next).title)
        XCTAssertEqual(shown(.previous)?.text, Action.switchLayout(target: .previous).title)
        XCTAssertEqual(shown(.chosen(id: "test.layout"))?.text, "test.layout")
        XCTAssertEqual(shown(.chosen(id: "test.layout"))?.hasHiddenCharacters, false)
        let hidden = shown(.chosen(id: "test\u{202E}.one\nRun nothing"))
        XCTAssertEqual(hidden?.hasHiddenCharacters, true)
        XCTAssertEqual(hidden?.text.contains("\u{202E}"), false)
        XCTAssertEqual(hidden?.text.contains("\n"), false)
    }

    // MARK: - Words

    func testEveryLanguageFindsTheActionByMacOSsWordForAnInputSource() {
        let words = ["en": "input source", "de": "Eingabequelle", "fr": "source de saisie", "es": "fuente de entrada",
                     "ru": "источник ввода", "uk": "джерело вводу", "pl": "źródło wprowadzania"]
        for (language, word) in words {
            Loc.$override.withValue(language) {
                XCTAssertTrue(ActionKind.switchLayout.keywords.joined(separator: " ").localizedCaseInsensitiveContains(word),
                              "\(language): \(word)")
            }
        }
    }

    func testTheShortcutListHasTheRowAndFindsItByItsModifier() {
        let rule = Rule(name: "x", trigger: .modifierTap(key: right), actions: [.hideFrontApp])
        let rows = ShortcutSheet.rows(rules: [rule], waiting: [], system: [])
        XCTAssertEqual(rows.map(\.id), [.rule(rule.id)], "it is a keyboard trigger")
        XCTAssertEqual(rows.first?.modifierWords.contains("cmd"), true)
        XCTAssertEqual(ShortcutSheet.filtered(rows, by: .all, query: "cmd", appName: { $0 }).count, 1)
        XCTAssertEqual(ShortcutSheet.filtered(rows, by: .all, query: "shift", appName: { $0 }).count, 0)
    }
}
