import XCTest
@testable import DexterityCore

/// Leader sequences in the key arbiter (#107, ADR-0052 part 2), hand-written timelines with made-up key numbers: 17 is a plain leader
/// (F13 in real life), 18 a leader with the four Hyper modifiers, 21 22 23 the keys that follow, 9 a key of no sequence, 53 Escape.
/// What these fix: the mode lives in the arbiter; it swallows the leader and every key after it (their ups too, even after the mode
/// ended); modifier changes and repeats never end or extend it; it ends by Escape, a key that matches nothing, a timeout (per key), a
/// rule that cannot run any more, keys that may not wait and every end, typing nothing.
final class SequenceTests: XCTestCase {
    private let leader: UInt16 = 17, hyperLeader: UInt16 = 18
    private let one: UInt16 = 21, two: UInt16 = 22, three: UInt16 = 23, other: UInt16 = 9, escape: UInt16 = 53

    static let a = Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: []), keys: ["keycode:21"]).canonical
    static let b = Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: []), keys: ["keycode:22", "keycode:23"]).canonical
    static let c = Trigger.keySequence(leader: KeyCombo(key: "keycode:18", modifiers: [.ctrl, .opt, .shift, .cmd]), keys: ["keycode:21"]).canonical

    private func set(timeout: TimeInterval = 1.0, _ triggers: [Trigger] = [a, b, c]) -> SequenceSet {
        KeyPressSettings(sequenceTimeout: timeout).sequenceSet(triggers: Set(triggers))
    }

    private struct Run {
        var arbiter: KeyArbiter
        var world = KeyWorld()
        var fired: [Trigger] = []
        mutating func send(_ event: KeyEvent, canWait: Bool = true) -> KeyDecision {
            let decision = arbiter.handle(event, canWait: canWait)
            world.apply(decision, to: event)
            fired += arbiter.takeTriggers()
            return decision
        }
        mutating func timeUp(_ now: TimeInterval) -> [KeyEvent] {
            let posts = arbiter.timeUp(now: now)
            world.receive(posts)
            fired += arbiter.takeTriggers()
            return posts
        }
    }

    private func make(timeout: TimeInterval = 1.0, _ triggers: [Trigger] = [a, b, c], recognizers: [any KeyRecognizer] = []) -> Run {
        var run = Run(arbiter: KeyArbiter(recognizers: recognizers, sequences: set(timeout: timeout, triggers)))
        run.arbiter.canFire = Self.noShortcuts
        return run
    }

    /// Every rule can run except a keyboard shortcut (no shortcut rule exists unless a test makes one).
    static let noShortcuts: (Trigger) -> Bool = { if case .keyboardShortcut = $0 { return false } else { return true } }

    private let allFour: KeyFlags = [.control, .option, .shift, .command]

    // MARK: The trigger

    func testTheSequenceIsCanonicalAndLenient() {
        let loose = Trigger.keySequence(leader: KeyCombo(key: "F13", modifiers: [.cmd, .ctrl]), keys: ["L", "R"])
        XCTAssertEqual(loose.canonical, .keySequence(leader: KeyCombo(key: "keycode:105", modifiers: [.ctrl, .cmd]), keys: ["l", "r"]))
        XCTAssertEqual(Trigger.sequence(leader: KeyCombo(key: "keycode:105", modifiers: []), keys: ["keycode:37"]),
                       .keySequence(leader: KeyCombo(key: "keycode:105", modifiers: []), keys: ["l"]), "the names a code has are used")
        let json = #"{"keySequence":{"leader":{"key":"W","modifiers":["cmd","ctrl"]},"keys":["L"]}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)).canonical,
                       .keySequence(leader: KeyCombo(key: "w", modifiers: [.ctrl, .cmd]), keys: ["l"]))
    }

    func testALeaderWithoutModifiersAndASequenceWithoutKeysAreRead() throws {
        func rule(_ trigger: String) throws -> Rule {
            let json = #"{"name":"R","actions":[{"hideFrontApp":{}}],"trigger":TRIG}"#.replacingOccurrences(of: "TRIG", with: trigger)
            return try JSONDecoder().decode(Rule.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try rule(#"{"keySequence":{"leader":{"key":"F13"},"keys":["L"]}}"#).trigger,
                       .sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]), "no modifiers: none")
        let none = try rule(#"{"keySequence":{"leader":{"key":"f13","modifiers":["cmd"]}}}"#)
        XCTAssertEqual(none.trigger, .keySequence(leader: KeyCombo(key: "keycode:105", modifiers: [.cmd]), keys: []), "no keys: none")
        XCTAssertFalse(none.trigger.hasUsableKeys, "and it never runs; the editor says why")
        XCTAssertEqual(none.trigger.sequenceUnusable, .noKeys)
        // The exact form still decodes as ever, and anything else broken is still unreadable.
        XCTAssertEqual(try rule(#"{"keySequence":{"leader":{"key":"w","modifiers":["cmd"]},"keys":["l"]}}"#).trigger,
                       .sequence(leader: KeyCombo(key: "w", modifiers: [.cmd]), keys: ["l"]))
        XCTAssertThrowsError(try rule(#"{"keySequence":{"keys":["l"]}}"#), "no leader at all")
        XCTAssertThrowsError(try rule(#"{"keyboardShortcut":{"combo":{"key":"a"}}}"#), "a shortcut without modifiers stays unreadable, as before")
        XCTAssertThrowsError(try rule(#"{"keySequence":{"leader":{"key":"f13","modifier":["cmd"]},"keys":["l"]}}"#), "a typo in the leader")
        XCTAssertThrowsError(try rule(#"{"keySequence":{"leader":{"key":"f13"},"keys":["l"],"timeout":3}}"#), "an unknown key of the sequence")
        XCTAssertThrowsError(try rule(#"{"keySequence":{"leader":{"key":"f13"},"keys":["l"]},"keyboardShortcut":{"combo":{"key":"a","modifiers":[]}}}"#), "two triggers in one object")
    }

    // MARK: The hint's content

    private func step(leader: SequenceLeader, typed: [UInt16] = [], options count: Int) -> SequenceStep {
        SequenceStep(leader: leader, typed: typed,
                     options: (0..<count).map { SequenceStep.Option(code: UInt16(0 + $0), trigger: nil, below: 2) })
    }

    func testALongListIsCutAndTheCountOfWhatIsNotShownIsRight() {
        let leader = SequenceLeader(code: 18, modifiers: [])
        for (count, shown, more) in [(3, 3, 0), (SequenceLimits.hintRows, SequenceLimits.hintRows, 0), (SequenceLimits.hintRows + 1, SequenceLimits.hintRows, 1),
                                     (SequenceLimits.hintRows + 7, SequenceLimits.hintRows, 7), (30, SequenceLimits.hintRows, 30 - SequenceLimits.hintRows)] {
            guard case .open(_, _, let rows, let notShown) = SequenceHintContent.make(step: step(leader: leader, options: count), name: { _ in nil }) else { return XCTFail() }
            XCTAssertEqual(rows.count, shown, "\(count) options")
            XCTAssertEqual(notShown, more, "\(count) options: the number of keys that are not listed")
        }
    }

    func testTheTitleOfTheHintHasTheLeadersModifiersAndTheKeysTypedSoFar() {
        let hyper = SequenceLeader(code: 13, modifiers: [.ctrl, .opt, .shift, .cmd])
        guard case .open(let title, _, _, _) = SequenceHintContent.make(step: step(leader: hyper, options: 1), name: { _ in nil }) else { return XCTFail() }
        XCTAssertEqual(title, "⌃⌥⇧⌘W", "the modifiers of the leader, then its key")
        guard case .open(let plain, _, _, _) = SequenceHintContent.make(step: step(leader: SequenceLeader(code: 105, modifiers: []), options: 1), name: { _ in nil }) else { return XCTFail() }
        XCTAssertEqual(plain, "F13")
        guard case .open(let leaderOnly, let typed, _, _) = SequenceHintContent.make(step: step(leader: SequenceLeader(code: 13, modifiers: [.cmd]), typed: [37, 15], options: 1), name: { _ in nil }) else { return XCTFail() }
        XCTAssertEqual(leaderOnly, "⌘W")
        XCTAssertEqual(typed, ["L", "R"])
        XCTAssertTrue(SequenceHintContent.make(step: step(leader: hyper, options: 1), name: { _ in nil }).accessibilityLabel.contains("⌃⌥⇧⌘W"), "VoiceOver reads it too")
    }

    func testWhatCanBeUsed() {
        func usable(_ leader: String, _ modifiers: [KeyModifier], _ keys: [String]) -> Bool {
            Trigger.keySequence(leader: KeyCombo(key: leader, modifiers: modifiers), keys: keys).hasUsableKeys
        }
        XCTAssertTrue(usable("w", [.ctrl, .opt, .shift, .cmd], ["l"]))
        XCTAssertTrue(usable("f13", [], ["l", "r", "j", "k"]))
        XCTAssertFalse(usable("f13", [], []), "at least one key")
        XCTAssertFalse(usable("f13", [], ["l", "r", "j", "k", "a"]), "at most four")
        XCTAssertFalse(usable("f13", [], ["escape"]), "Escape leaves the mode")
        XCTAssertFalse(usable("f13", [], ["command"]), "a modifier follows nothing")
        XCTAssertFalse(usable("f13", [], ["capslock"]))
        XCTAssertFalse(usable("f13", [], ["nosuchkey"]))
        XCTAssertFalse(usable("command", [], ["l"]), "a modifier key is no leader")
        XCTAssertFalse(usable("escape", [], ["l"]), "a plain Escape cannot lead")
        XCTAssertTrue(usable("escape", [.ctrl], ["l"]))
        XCTAssertFalse(usable("nosuchkey", [], ["l"]))
    }

    func testTheFingerprintChangesWithEveryPartAndNotWithSpelling() {
        func print(_ trigger: Trigger) -> RuleFingerprint { Rule(name: "x", trigger: trigger, actions: [.hideFrontApp]).fingerprint }
        let base = Trigger.sequence(leader: KeyCombo(key: "w", modifiers: [.ctrl, .opt]), keys: ["l", "r"])
        XCTAssertEqual(print(base), print(.keySequence(leader: KeyCombo(key: "W", modifiers: [.opt, .ctrl]), keys: ["L", "R"])))
        XCTAssertNotEqual(print(base), print(.sequence(leader: KeyCombo(key: "e", modifiers: [.ctrl, .opt]), keys: ["l", "r"])))
        XCTAssertNotEqual(print(base), print(.sequence(leader: KeyCombo(key: "w", modifiers: [.ctrl]), keys: ["l", "r"])))
        XCTAssertNotEqual(print(base), print(.sequence(leader: KeyCombo(key: "w", modifiers: [.ctrl, .opt]), keys: ["r", "l"])), "order matters")
        XCTAssertNotEqual(print(base), print(.sequence(leader: KeyCombo(key: "w", modifiers: [.ctrl, .opt]), keys: ["l"])))
    }

    func testTheTitleNamesTheKeysAndAnUnusableOneSaysSo() {
        XCTAssertFalse(Trigger.defaultSequence.title.isEmpty)
        XCTAssertTrue(Trigger.defaultSequence.title.contains("⌃⌥⇧⌘Space"), Trigger.defaultSequence.title)
        XCTAssertTrue(Trigger.defaultSequence.hasUsableKeys)
        XCTAssertNotNil(Trigger.defaultSequence.sequenceParts)
        // W is still a normal choice of leader with Hyper.
        XCTAssertTrue(Trigger.sequence(leader: KeyCombo(key: "w", modifiers: KeyModifier.allCases), keys: ["l"]).hasUsableKeys)
        XCTAssertTrue(Trigger.sequenceLeaderChoices.contains("w"))
        XCTAssertTrue(Trigger.sequenceLeaderChoices.contains("space"))
        XCTAssertFalse(Trigger.keySequence(leader: KeyCombo(key: "nosuch", modifiers: []), keys: ["l"]).title.isEmpty)
    }

    func testArmingIsInAFixedOrderAndDropsALeaderThatIsAHolder() {
        let s = KeyPressSettings(sequenceTimeout: 9).sequenceSet(triggers: [Self.b, Self.c, Self.a])
        XCTAssertEqual(s.entries.map(\.trigger), [Self.a, Self.b, Self.c], "leader, modifiers, keys: the same whatever the set's order")
        XCTAssertEqual(s.entries.map { $0.leader.code }, [17, 17, 18])
        XCTAssertEqual(s.timeout, 5, "the time is clamped")
        XCTAssertEqual(KeyPressSettings(sequenceTimeout: 0).sequenceTimeout, 0.5)
        XCTAssertEqual(KeyPressSettings(sequenceTimeout: .nan).sequenceTimeout, 2)
        let dropped = KeyPressSettings().sequenceSet(triggers: [Self.a, Self.c], keyHolders: [17, 18])
        XCTAssertEqual(dropped.entries.map { $0.leader.code }, [18], "a plain leader that is a holder's key is left out; one with modifiers stays")
        XCTAssertTrue(KeyPressSettings().sequenceSet(triggers: [.keySequence(leader: KeyCombo(key: "nosuch", modifiers: []), keys: ["l"])]).entries.isEmpty)
        XCTAssertFalse(s.ids.contains { $0.contains("w") }, "numbers only")
    }

    func testTheTimeoutIsASettingThatIsReadLeniently() throws {
        XCTAssertEqual(try JSONDecoder().decode(KeyPressSettings.self, from: Data(#"{"sequenceTimeout":3}"#.utf8)).sequenceTimeout, 3)
        XCTAssertEqual(try JSONDecoder().decode(KeyPressSettings.self, from: Data(#"{"sequenceTimeout":"x"}"#.utf8)).sequenceTimeout, 2)
        XCTAssertEqual(try JSONDecoder().decode(KeyPressSettings.self, from: Data(#"{"sequenceTimeout":99}"#.utf8)).sequenceTimeout, 5)
        XCTAssertEqual(try JSONDecoder().decode(KeyPressSettings.self, from: Data("{}".utf8)).sequenceTimeout, 2)
        var settings = ModuleSettings()
        KeyPressSettings(sequenceTimeout: 3).write(into: &settings)
        XCTAssertEqual(KeyPressSettings(settings: settings).sequenceTimeout, 3)
    }

    // MARK: The mode

    func testALeaderThenAKeyRunsTheRuleAndTypesNothing() {
        var r = make()
        XCTAssertEqual(r.send(.down(leader, at: 1.0)), .swallow, "the leader is swallowed")
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.up(leader, at: 1.05)), .swallow, "its up too")
        XCTAssertEqual(r.send(.down(one, at: 1.2)), .swallow)
        XCTAssertEqual(r.fired, [Self.a])
        XCTAssertFalse(r.arbiter.isInSequence, "a complete match leaves the mode")
        XCTAssertEqual(r.send(.up(one, at: 1.25)), .swallow, "the up of a key the mode took is swallowed after the mode ended")
        XCTAssertEqual(r.send(.down(one, at: 1.5)), .pass, "typed again, normally")
        XCTAssertEqual(r.send(.up(one, at: 1.55)), .pass)
        XCTAssertEqual(r.world.log.map(\.code), [one, one])
        XCTAssertTrue(r.arbiter.isIdle)
    }

    func testTwoKeysAndEachHasItsOwnTime() {
        var r = make(timeout: 1.0)
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.05))
        _ = r.send(.down(two, at: 1.9)); _ = r.send(.up(two, at: 1.95))
        XCTAssertTrue(r.arbiter.isInSequence, "0.9 s after the leader: each key has its own second")
        XCTAssertEqual(r.arbiter.deadline, 2.9, "from the last key, not from the leader")
        _ = r.send(.down(three, at: 2.8)); _ = r.send(.up(three, at: 2.85))
        XCTAssertEqual(r.fired, [Self.b])
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertTrue(r.world.log.isEmpty)
    }

    func testAKeyThatMatchesNothingLeavesWithAMissAndTypesNothing() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.05))
        XCTAssertEqual(r.arbiter.sequenceMisses, 0)
        XCTAssertEqual(r.send(.down(other, at: 1.2)), .swallow)
        XCTAssertEqual(r.arbiter.sequenceMisses, 1)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.up(other, at: 1.25)), .swallow, "its up too")
        XCTAssertEqual(r.fired, [])
        XCTAssertEqual(r.send(.down(other, at: 1.5)), .pass)
        XCTAssertEqual(r.send(.up(other, at: 1.55)), .pass)
    }

    func testEscapeLeavesSilently() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.05))
        XCTAssertEqual(r.send(.down(escape, at: 1.2)), .swallow)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.arbiter.sequenceMisses, 0, "no notice for a deliberate Escape")
        XCTAssertEqual(r.send(.up(escape, at: 1.25)), .swallow)
        XCTAssertEqual(r.send(.down(escape, at: 1.5)), .pass, "Escape types normally outside the mode")
    }

    func testTheTimerEndsItAndNothingIsTyped() {
        var r = make(timeout: 0.5)
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.05))
        XCTAssertEqual(r.arbiter.deadline, 1.5)
        XCTAssertNotNil(r.arbiter.sequenceStep)
        XCTAssertEqual(r.timeUp(1.4), [])
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertEqual(r.timeUp(1.5), [], "nothing is typed")
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertNil(r.arbiter.sequenceStep)
        XCTAssertNil(r.arbiter.deadline)
        XCTAssertTrue(r.arbiter.isIdle)
        XCTAssertTrue(r.world.log.isEmpty)
    }

    func testAKeyAfterTheTimeoutIsTypedWhenTheTimerWasLate() {
        var r = make(timeout: 0.5)
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.05))
        XCTAssertEqual(r.send(.down(one, at: 1.6)), .pass, "the timer never ran: the event itself finds the mode over")
        XCTAssertEqual(r.fired, [])
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.up(one, at: 1.65)), .pass)
    }

    func testRepeatsAreSwallowedAndNeitherCountNorExtendTheTime() {
        var r = make(timeout: 1.0)
        _ = r.send(.down(leader, at: 1.0))
        XCTAssertEqual(r.send(.down(leader, at: 1.3, isRepeat: true)), .swallow)
        XCTAssertEqual(r.send(.down(leader, at: 1.9, isRepeat: true)), .swallow)
        XCTAssertEqual(r.arbiter.deadline, 2.0, "repeats do not move it")
        _ = r.send(.up(leader, at: 1.95))
        XCTAssertEqual(r.send(.down(one, at: 2.1)), .pass, "a second after the leader: over")
    }

    func testALeaderIsTypedWhereKeysMayNotWait() {
        var r = make()
        XCTAssertEqual(r.send(.down(leader, at: 1.0), canWait: false), .pass, "Dexterity's own window, Pause, sleep: the key is typed")
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.up(leader, at: 1.05)), .pass)
    }

    func testARepeatOfTheLeaderAfterTheModeEndedStartsNoNewMode() {
        var r = make(timeout: 0.5)
        _ = r.send(.down(leader, at: 1.0))
        XCTAssertEqual(r.send(.down(leader, at: 1.7, isRepeat: true)), .swallow, "the same press, still taken")
        XCTAssertFalse(r.arbiter.isInSequence, "a repeat is never a new leader")
        XCTAssertEqual(r.send(.down(leader, at: 1.8, isRepeat: true)), .swallow)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.up(leader, at: 1.9)), .swallow)
    }

    func testAMappedKeyWhoseUpWasLostIsLetGoWhenTheModePressesItAgain() {
        let layer = Layer(key: "space", tap: .nothing, remaps: [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "left")])
        let recognizers = LayerSettings(layers: [layer], holdTime: 0.2, decision: .onRelease).recognizers()
        var r = Run(arbiter: KeyArbiter(recognizers: recognizers, sequences: set(timeout: 3)))
        r.arbiter.canFire = Self.noShortcuts
        let space: UInt16 = 49, h: UInt16 = 4, j: UInt16 = 38
        _ = r.send(.down(space, at: 1.00)); _ = r.send(.down(j, at: 1.03)); _ = r.send(.up(j, at: 1.06))
        _ = r.send(.down(h, at: 1.10))
        XCTAssertTrue(r.world.down.contains(123), "Left is down for h")
        // h's up never comes. The leader starts the mode, and h is pressed again inside it: the old press is closed first.
        _ = r.send(.down(leader, at: 1.2))
        XCTAssertTrue(r.arbiter.isInSequence)
        let decision = r.send(.down(h, at: 1.3))
        XCTAssertFalse(r.world.down.contains(123), "Left was let go with the old press, not left down until the end: \(decision)")
        _ = r.send(.up(h, at: 1.4)); _ = r.send(.up(leader, at: 1.45)); _ = r.send(.up(space, at: 1.5))
        _ = r.arbiter.endAll()
        XCTAssertEqual(r.world.down, [])
    }

    // MARK: Review round 2 (#128)

    /// Waits for a made-up key (30) for 0.8 s whatever else is pressed, then lets it go as typed.
    private struct Stall: KeyRecognizer {
        var id: String { "test-stall" }
        var maxWait: TimeInterval { 0.8 }
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == 30, first.isDown == true else { return .no }
            return .maybe
        }
    }

    func testACombinationAShortcutRuleUsesIsNotTakenForALeader() {
        var r = make()
        let shortcut = Trigger.keyboardShortcut(combo: KeyCombo(key: "t", modifiers: []))
        r.arbiter.canFire = { $0 == shortcut || $0.isKeySequence }
        XCTAssertEqual(r.send(.down(leader, at: 1.0)), .pass, "the shortcut runs, no sequence starts")
        XCTAssertFalse(r.arbiter.isInSequence)
        _ = r.send(.up(leader, at: 1.05))
        // Where that shortcut cannot run (another app, not approved, off) the same key is the leader.
        r.arbiter.canFire = { $0.isKeySequence }
        _ = r.send(.down(leader, at: 2.0))
        XCTAssertTrue(r.arbiter.isInSequence)
        // Only the exact combination: a shortcut with another modifier is another key.
        _ = r.arbiter.endAll()
        let other = Trigger.keyboardShortcut(combo: KeyCombo(key: "t", modifiers: [.cmd]))
        r.arbiter.canFire = { $0 == other || $0.isKeySequence }
        _ = r.send(.down(leader, at: 3.0))
        XCTAssertTrue(r.arbiter.isInSequence)
    }

    func testATypedKeyWhoseUpWasLostIsLetGoWhenTheModeTakesItsNextPress() {
        var r = make()
        XCTAssertEqual(r.send(.down(one, at: 0.5)), .pass, "typed outside the mode; its up is lost")
        _ = r.send(.down(leader, at: 1.0))
        XCTAssertEqual(r.send(.down(one, at: 1.1)), .replace([.up(one, at: 1.1)]), "the old press is let go, the new one is the mode's")
        XCTAssertFalse(r.world.down.contains(one), "nothing stays down in the app")
        XCTAssertEqual(r.send(.up(one, at: 1.2)), .swallow)
    }

    func testALeaderWhoseUpWasLostIsLetGoWhenItStartsTheModeAgain() {
        var r = make()
        // The leader went on as typed where no rule could run (so it is a typed press whose up is lost), then a rule can run.
        XCTAssertEqual(r.send(.down(leader, at: 0.5), canWait: false), .pass)
        guard case .replace(let posts) = r.send(.down(leader, at: 1.0)) else { return XCTFail("the old press was not let go") }
        XCTAssertEqual(posts.map(\.code), [leader])
        XCTAssertEqual(posts.first?.kind, .up)
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertFalse(r.world.down.contains(leader))
    }

    func testATypedKeyHeldOnAnotherKeyboardIsLetGoWhenTheModeTakesTheSameKey() {
        var r = make()
        XCTAssertEqual(r.send(.down(one, at: 0.5)), .pass)
        _ = r.send(.down(leader, at: 1.0))
        _ = r.send(.down(one, at: 1.1))
        XCTAssertEqual(r.send(.up(one, at: 1.3)), .swallow, "the other keyboard's up: already let go")
        XCTAssertEqual(r.world.down, [], "the leader was swallowed; the key is not down in the app")
    }

    func testAModifierChangeInTheModeNeverOverwritesAnOpenHolderPress() {
        let hyper: ModifierKeys = [.ctrl, .opt, .shift, .cmd]
        var r = make(recognizers: [HeldModifiersRecognizer(code: 61, modifiers: hyper, tap: .nothing, holdTime: 0.2)])
        _ = r.send(.down(61, at: 1.0))
        _ = r.send(.down(hyperLeader, at: 1.3, flags: allFour))
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertFalse(r.arbiter.heldModifierFlags.isEmpty, "the holder holds the four modifiers")
        // The same key arrives again as a modifier change (another keyboard): counted like any second press, never overwritten.
        let change = KeyEvent(code: 61, kind: .flagsChanged, flags: KeyFlags(rawValue: KeyFlags.deviceBit(forModifierCode: 61)!), time: 1.4)
        _ = r.send(change)
        XCTAssertTrue(r.arbiter.isInSequence, "a modifier change never ends the mode")
        _ = r.send(.up(61, at: 1.5))
        XCTAssertFalse(r.arbiter.heldModifierFlags.isEmpty, "one of two presses is still down")
        _ = r.send(.up(61, at: 1.55))
        XCTAssertTrue(r.arbiter.heldModifierFlags.isEmpty, "the last up lets go: the holder is not orphaned")
        _ = r.arbiter.endAll()
    }

    func testALeaderThatWaitedBehindAnotherKeyStartsItsTimeWhenItIsDecided() {
        var r = make(timeout: 0.5, recognizers: [Stall()])
        XCTAssertEqual(r.send(.down(30, at: 0.0)), .swallow, "waits")
        XCTAssertEqual(r.send(.down(leader, at: 0.1)), .swallow, "queued behind it")
        _ = r.timeUp(0.8)
        XCTAssertTrue(r.arbiter.isInSequence, "decided at 0.8: the mode is not over before it began")
        XCTAssertEqual(r.arbiter.deadline, 1.3, "its 0.5 s run from when it was decided")
        _ = r.send(.up(leader, at: 0.85))
        XCTAssertEqual(r.send(.down(one, at: 1.0)), .swallow)
        XCTAssertEqual(r.fired, [Self.a])
    }

    func testWhileALayerMapsTheLeadersKeyTheLayerWinsAndNoModeStarts() {
        let layer = Layer(key: "space", tap: .nothing, remaps: [LayerRemap(from: "keycode:17", to: "left")])
        let recognizers = LayerSettings(layers: [layer], holdTime: 0.2, decision: .onRelease).recognizers()
        var r = Run(arbiter: KeyArbiter(recognizers: recognizers, sequences: set(timeout: 3)))
        r.arbiter.canFire = Self.noShortcuts
        let space: UInt16 = 49
        _ = r.send(.down(space, at: 1.00)); _ = r.send(.down(one, at: 1.03)); _ = r.send(.up(one, at: 1.06))
        guard case .replace(let posts) = r.send(.down(leader, at: 1.1)) else { return XCTFail("not mapped") }
        XCTAssertEqual(posts.map(\.code), [123])
        XCTAssertFalse(r.arbiter.isInSequence, "the layer maps this key: no sequence")
        _ = r.send(.up(leader, at: 1.2)); _ = r.send(.up(space, at: 1.3))
        // The layer is off again: the same key starts the mode.
        _ = r.send(.down(leader, at: 2.0))
        XCTAssertTrue(r.arbiter.isInSequence)
    }

    func testInsideTheModeKeysAreMatchedByThePhysicalKeyWhateverALayerMaps() {
        let layer = Layer(key: "space", tap: .nothing, remaps: [LayerRemap(from: "keycode:21", to: "left"), LayerRemap(from: "keycode:24", to: "right")])
        let recognizers = LayerSettings(layers: [layer], holdTime: 0.2, decision: .onRelease).recognizers()
        var r = Run(arbiter: KeyArbiter(recognizers: recognizers, sequences: set(timeout: 3)))
        r.arbiter.canFire = Self.noShortcuts
        _ = r.send(.down(49, at: 1.00)); _ = r.send(.down(24, at: 1.03)); _ = r.send(.up(24, at: 1.06))
        _ = r.send(.down(leader, at: 1.1))
        XCTAssertTrue(r.arbiter.isInSequence, "the layer maps keys 21 and 24, not the leader")
        XCTAssertEqual(r.send(.down(one, at: 1.2)), .swallow)
        XCTAssertEqual(r.fired, [Self.a], "key 21 matched as itself, not as the key the layer would make of it")
    }

    func testRepeatsOfAKeyTheModeTookOutliveTheMode() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        XCTAssertEqual(r.send(.down(one, at: 1.1)), .swallow)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.down(one, at: 1.2, isRepeat: true)), .swallow, "still the same press")
        XCTAssertEqual(r.send(.up(one, at: 1.3)), .swallow)
    }

    func testModifierChangesGoOnAndNeverEndIt() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        let shiftDown = KeyEvent(code: 56, kind: .flagsChanged, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 1.1)
        XCTAssertEqual(r.send(shiftDown), .pass)
        XCTAssertTrue(r.arbiter.isInSequence)
        let shiftUp = KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.2)
        XCTAssertEqual(r.send(shiftUp), .pass)
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.down(one, at: 1.3)), .swallow)
        XCTAssertEqual(r.fired, [Self.a])
    }

    func testAKeyDownBeforeTheModeKeepsItsOwnFate() {
        var r = make()
        XCTAssertEqual(r.send(.down(other, at: 0.9)), .pass)
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        XCTAssertEqual(r.send(.down(other, at: 1.05, isRepeat: true)), .pass, "its repeats are its own")
        XCTAssertEqual(r.send(.up(other, at: 1.1)), .pass, "and its up goes on: it is not stuck")
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertEqual(r.world.down, [])
    }

    func testAPressThatIsOpenIsClosedByTheNextOneOnAnotherKeyboard() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        _ = r.send(.down(leader, at: 1.1))   // a second keyboard: the leader again, not a repeat
        XCTAssertFalse(r.arbiter.isInSequence, "the leader is not a key of the sequences: the mode ends")
        XCTAssertEqual(r.arbiter.sequenceMisses, 1)
        _ = r.send(.up(leader, at: 1.2))
        _ = r.send(.up(leader, at: 1.3))
        XCTAssertEqual(r.send(.down(leader, at: 3.0)), .swallow, "a fresh leader works after it")
        XCTAssertTrue(r.arbiter.isInSequence)
    }

    func testTheShorterSequenceRunsAtOnceSoTheLongerNeverCan() {
        let long = Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: []), keys: ["keycode:21", "keycode:22"]).canonical
        var r = make([Self.a, long])
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        XCTAssertEqual(r.arbiter.sequenceStep?.options, [.init(code: one, trigger: Self.a, below: 0)])
        _ = r.send(.down(one, at: 1.1))
        XCTAssertEqual(r.fired, [Self.a])
        XCTAssertFalse(r.arbiter.isInSequence)
    }

    func testWhereTheShorterCannotRunTheLongerCan() {
        let long = Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: []), keys: ["keycode:21", "keycode:22"]).canonical
        var r = make([Self.a, long])
        r.arbiter.canFire = { $0 != Self.a && Self.noShortcuts($0) }
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        XCTAssertEqual(r.arbiter.sequenceStep?.options, [.init(code: one, trigger: nil, below: 1)])
        _ = r.send(.down(one, at: 1.1)); _ = r.send(.up(one, at: 1.12))
        XCTAssertTrue(r.arbiter.isInSequence)
        _ = r.send(.down(two, at: 1.2))
        XCTAssertEqual(r.fired, [long])
    }

    /// #129: a key whose rule would not run any more has no row, so it does not read as "More keys follow (0)".
    func testAHintKeyWhoseRuleHasNoNameHasNoRow() {
        let hyper = SequenceLeader(code: 13, modifiers: [.cmd])
        let gone = SequenceStep(leader: hyper, typed: [], options: [SequenceStep.Option(code: 37, trigger: .trackpadTap(fingers: 3), below: 0)])
        let content = SequenceHintContent.make(step: gone, name: { _ in nil })
        guard case .open(_, _, let rows, _) = content else { return XCTAssertEqual(content, .closed) }
        XCTAssertFalse(rows.contains { $0.name == nil && $0.count == 0 }, "\(rows)")
    }

    /// #129: the picker shows a key it cannot use instead of being blank.
    func testAnUnusableSequenceKeyStaysInItsPicker() {
        for key in ["escape", "cmd"] where KeyCodes.code(for: key) != nil {
            XCTAssertTrue(Trigger.sequenceKeyChoices(including: key).contains(key), key)
        }
        XCTAssertTrue(Trigger.sequenceKeyChoices(including: "escape").contains("escape"))
    }

    func testHintOptionsFollowTheKeysTyped() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        XCTAssertEqual(r.arbiter.sequenceStep?.options.map(\.code), [one, two])
        XCTAssertEqual(r.arbiter.sequenceStep?.options.map(\.below), [0, 1])
        XCTAssertEqual(r.arbiter.sequenceStep?.typed, [])
        _ = r.send(.down(two, at: 1.1))
        XCTAssertEqual(r.arbiter.sequenceStep?.typed, [two])
        XCTAssertEqual(r.arbiter.sequenceStep?.options, [.init(code: three, trigger: Self.b, below: 0)])
    }

    // MARK: The leader

    func testALeaderIsMatchedByExactModifiers() {
        var r = make()
        XCTAssertEqual(r.send(.down(hyperLeader, at: 1.0, flags: [.command])), .pass, "not Hyper: an ordinary key")
        _ = r.send(.up(hyperLeader, at: 1.02, flags: [.command]))
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.down(hyperLeader, at: 2.0, flags: allFour)), .swallow)
        XCTAssertTrue(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.down(leader, at: 2.2, flags: [.shift])), .swallow, "the leader is no key that follows: it matches nothing")
        XCTAssertEqual(r.arbiter.sequenceMisses, 1)
        XCTAssertEqual(r.send(.down(leader, at: 4.0, flags: [.shift])), .pass, "a plain leader needs no modifier at all: with Shift it is typed")
    }

    func testAKeyIsNoLeaderWhereNoRuleCanRunItsSequence() {
        var r = make()
        r.arbiter.canFire = { _ in false }
        XCTAssertEqual(r.send(.down(leader, at: 1.0)), .pass, "typed as it is")
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.up(leader, at: 1.05)), .pass)
    }

    func testALeaderBehindAWaitingKeyStartsWhenItIsDecided() {
        var r = make(recognizers: [KeyTest.TapOrHold()])
        XCTAssertEqual(r.send(.down(KeyTest.tapKey, at: 1.0)), .swallow, "waits")
        // The leader is the second key: the waiting key becomes Command (a made-up hold) and the leader, decided next, starts the mode.
        guard case .replace(let posts) = r.send(.down(leader, at: 1.05)) else { return XCTFail() }
        XCTAssertEqual(posts.map(\.code), [KeyTest.command])
        XCTAssertTrue(r.arbiter.isInSequence, "decided in its turn, after the key that waited (this test recognizer holds nothing for the user)")
    }

    // MARK: Hyper

    func testHyperWMadeFromTheHyperKeyIsALeaderAndHyperHeldThroughTheSequenceStillMatches() {
        var r = make(recognizers: [KeyTest.hyper(tap: .nothing, holdTime: 0.5)])
        let hyperKey = KeyTest.hyperKey
        XCTAssertEqual(r.send(.down(hyperKey, at: 1.0)), .swallow)
        // The leader key goes down while Hyper is held: the four modifiers are posted, then the key is the leader.
        let decision = r.send(.down(hyperLeader, at: 1.1))
        guard case .replace(let posts) = decision else { return XCTFail("\(decision)") }
        XCTAssertEqual(posts.map(\.code), [59, 58, 56, 55], "the four modifiers go down, the leader itself is swallowed")
        XCTAssertTrue(r.arbiter.isInSequence)
        _ = r.send(.up(hyperLeader, at: 1.15))
        // The next key, with Hyper still held: the letter ignores the modifiers still held from the leader.
        XCTAssertEqual(r.send(.down(one, at: 1.3, flags: [])), .swallow)
        XCTAssertEqual(r.fired, [Self.c])
        _ = r.send(.up(one, at: 1.35))
        XCTAssertEqual(r.send(.up(hyperKey, at: 1.5)).isReplace, true, "Hyper lets go of its modifiers")
        XCTAssertEqual(r.world.down, [], "nothing stays down")
        XCTAssertTrue(r.arbiter.isIdle)
    }

    func testAModifierNewlyHeldInTheModeMakesAShortcutThatMatchesNothing() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        XCTAssertEqual(r.send(.down(one, at: 1.1, flags: [.command])), .swallow)
        XCTAssertEqual(r.fired, [])
        XCTAssertEqual(r.arbiter.sequenceMisses, 1)
    }

    /// A modifier change as the keyboard sends it: the modifier key `code` goes down (its device bit is set) or up, `flags` after it.
    private func modifier(_ code: UInt16, down: Bool, _ flags: KeyFlags, at time: TimeInterval) -> KeyEvent {
        var all = flags
        if down { all.formUnion(KeyFlags(rawValue: KeyFlags.deviceBit(forModifierCode: code)!)) }
        return KeyEvent(code: code, kind: .flagsChanged, flags: all, time: time)
    }

    func testAModifierOfTheLeaderLetGoAndPressedAnewMakesTheNextKeyAShortcut() {
        // Each of ⌘, ⌃ and ⌥ on its own as the leader's modifier: held through the sequence it is "still held from the leader"; let go
        // and pressed anew it is a new modifier and the key is a shortcut that matches nothing.
        for (name, code, flag, key) in [("command", UInt16(55), KeyFlags.command, KeyModifier.cmd), ("control", 59, .control, .ctrl), ("option", 58, .option, .opt)] {
            let trigger = Trigger.keySequence(leader: KeyCombo(key: "keycode:18", modifiers: [key]), keys: ["keycode:21"]).canonical
            var held = make([trigger])
            _ = held.send(modifier(code, down: true, flag, at: 0.9))
            XCTAssertEqual(held.send(.down(hyperLeader, at: 1.0, flags: flag)), .swallow, name)
            XCTAssertEqual(held.send(.down(one, at: 1.2, flags: flag)), .swallow, name)
            XCTAssertEqual(held.fired, [trigger], "\(name) held through the whole sequence still matches")

            var anew = make([trigger])
            _ = anew.send(modifier(code, down: true, flag, at: 0.9))
            _ = anew.send(.down(hyperLeader, at: 1.0, flags: flag)); _ = anew.send(.up(hyperLeader, at: 1.02, flags: flag))
            XCTAssertEqual(anew.send(modifier(code, down: false, [], at: 1.1)), .pass, "the modifier change goes on and ends nothing")
            XCTAssertTrue(anew.arbiter.isInSequence, name)
            _ = anew.send(modifier(code, down: true, flag, at: 1.2))
            XCTAssertEqual(anew.send(.down(one, at: 1.3, flags: flag)), .swallow, name)
            XCTAssertEqual(anew.fired, [], "\(name) pressed anew: a shortcut, no match")
            XCTAssertEqual(anew.arbiter.sequenceMisses, 1, name)
            XCTAssertFalse(anew.arbiter.isInSequence, name)
            XCTAssertEqual(anew.world.down.filter { $0 == one }, [], "nothing typed")
        }
    }

    func testAModifierLetGoWhoseChangeWasNeverSeenIsFoundOutByTheFlagsOfTheNextKey() {
        // The leader holds ⌘; the up of ⌘ never reached the arbiter (a blind moment), but the next key shows no ⌘ in its flags: ⌘ was
        // let go. When a later key shows ⌘ again it is a ⌘ pressed anew: a shortcut, which matches nothing.
        let trigger = Trigger.keySequence(leader: KeyCombo(key: "keycode:18", modifiers: [.cmd]), keys: ["keycode:22", "keycode:23"]).canonical
        var r = make([trigger])
        _ = r.send(.down(hyperLeader, at: 1.0, flags: .command)); _ = r.send(.up(hyperLeader, at: 1.02, flags: .command))
        XCTAssertEqual(r.send(.down(two, at: 1.1, flags: [])), .swallow, "no ⌘ in the flags: it was let go")
        XCTAssertTrue(r.arbiter.isInSequence, "the first key leads on")
        XCTAssertEqual(r.send(.down(three, at: 1.2, flags: .command)), .swallow)
        XCTAssertEqual(r.fired, [], "⌘ again is a new one")
        XCTAssertEqual(r.arbiter.sequenceMisses, 1)
        // The control: ⌘ held through both keys.
        var held = make([trigger])
        _ = held.send(.down(hyperLeader, at: 1.0, flags: .command)); _ = held.send(.up(hyperLeader, at: 1.02, flags: .command))
        _ = held.send(.down(two, at: 1.1, flags: .command))
        _ = held.send(.down(three, at: 1.2, flags: .command))
        XCTAssertEqual(held.fired, [trigger])
    }

    func testHyperWLetGoOfEverythingThenCommandQMatchesNothingAndTypesNothing() {
        var r = make(recognizers: [KeyTest.hyper(tap: .nothing, holdTime: 0.5)])
        _ = r.send(.down(KeyTest.hyperKey, at: 1.0))
        _ = r.send(.down(hyperLeader, at: 1.1))
        XCTAssertTrue(r.arbiter.isInSequence)
        _ = r.send(.up(hyperLeader, at: 1.15))
        // Everything is let go: Hyper's key lets go of its four modifiers.
        _ = r.send(.up(KeyTest.hyperKey, at: 1.3))
        XCTAssertTrue(r.arbiter.heldModifierFlags.isEmpty)
        XCTAssertTrue(r.arbiter.isInSequence, "the mode outlives the modifiers")
        // ⌘ pressed anew, then a key of the sequence: a shortcut, which matches nothing.
        _ = r.send(modifier(55, down: true, .command, at: 1.4))
        XCTAssertEqual(r.send(.down(one, at: 1.5, flags: .command)), .swallow)
        XCTAssertEqual(r.fired, [], "no match")
        XCTAssertEqual(r.arbiter.sequenceMisses, 1)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.world.down.filter { $0 == one }, [], "nothing typed")
        XCTAssertEqual(r.send(.up(one, at: 1.55, flags: .command)), .swallow)
    }

    // MARK: Repeats after an end (ADR-0052, a refinement of "an end types nothing")

    func testTheRepeatsOfAKeyTheModeTookStaySwallowedAfterAnEndUntilItsUpOrItsNextPress() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        _ = r.send(.down(two, at: 1.2))
        XCTAssertTrue(r.arbiter.isInSequence, "leader, then 22: the mode is still on")
        _ = r.arbiter.endAll()
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.send(.down(two, at: 1.3, isRepeat: true)), .swallow, "a held key does not start typing")
        XCTAssertEqual(r.send(.down(two, at: 1.35, isRepeat: true)), .swallow)
        XCTAssertEqual(r.send(.down(leader, at: 1.36, isRepeat: true)), .swallow, "the leader too")
        XCTAssertEqual(r.world.down, [])
        // The up goes on as typed, as it always did after an end; the guard is gone with it.
        XCTAssertEqual(r.send(.up(two, at: 1.4)), .pass)
        XCTAssertEqual(r.send(.down(two, at: 1.5, isRepeat: true)), .pass, "no up, no press: nothing to hold back any more")
    }

    func testALostUpNeverLeavesTheGuardOnForAKeyPressedAgain() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        _ = r.send(.down(two, at: 1.1))
        _ = r.arbiter.endAll()
        XCTAssertEqual(r.send(.down(two, at: 1.2, isRepeat: true)), .swallow)
        // The up of 22 never came, and the key is pressed again (a real press): decided fresh, and its repeats follow that decision.
        XCTAssertEqual(r.send(.down(two, at: 3.0)), .pass, "no mode, no leader: a key of no rule")
        XCTAssertEqual(r.send(.down(two, at: 3.1, isRepeat: true)), .pass, "the guard is gone: it types as a held key does")
    }

    func testTheGuardEndsWhenNothingIsArmedAnyMore() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.down(two, at: 1.1))
        _ = r.arbiter.endAll()
        XCTAssertFalse(r.arbiter.repeatGuard.isEmpty)
        _ = r.arbiter.configure([])
        XCTAssertTrue(r.arbiter.repeatGuard.isEmpty, "the tap no longer sees the key's up or its repeats")
    }

    func testAKeyTypedNormallyAndHeldDuringAnEndGoesOnRepeating() {
        // Delete or an arrow held while Pause is pressed: it was typed, so it is not a taken key; its repeats must not stop.
        var r = make()
        XCTAssertEqual(r.send(.down(other, at: 1.0)), .pass)
        _ = r.arbiter.endAll()
        XCTAssertEqual(r.send(.down(other, at: 1.4, isRepeat: true)), .pass)
        XCTAssertEqual(r.send(.down(other, at: 1.45, isRepeat: true)), .pass)
        XCTAssertEqual(r.send(.up(other, at: 1.5)), .pass)
    }

    func testALostUpANewPressThatIsTypedAnEndAndThenARepeatPasses() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.down(two, at: 1.1))
        _ = r.arbiter.endAll()
        XCTAssertTrue(r.arbiter.repeatGuard.contains(two))
        // The up of 22 never came. A new real press is typed (no mode now), which ends the guard; an end follows; the repeat passes.
        XCTAssertEqual(r.send(.down(two, at: 3.0)), .pass)
        XCTAssertFalse(r.arbiter.repeatGuard.contains(two))
        _ = r.arbiter.endAll()
        XCTAssertEqual(r.send(.down(two, at: 3.3, isRepeat: true)), .pass)
    }

    func testTheRepeatsOfAKeyAChordSwallowedStaySwallowedAfterAnEnd() {
        let chord = ChordRecognizer(first: 13, second: 4, window: 0.1, trigger: .chord("w", "a"))
        var r = make([], recognizers: [chord])
        _ = r.send(.down(13, at: 1.0)); _ = r.send(.down(4, at: 1.03))
        XCTAssertEqual(r.fired, [.chord("w", "a")])
        _ = r.arbiter.endAll()
        XCTAssertEqual(r.send(.down(4, at: 1.3, isRepeat: true)), .swallow)
        XCTAssertEqual(r.send(.down(13, at: 1.31, isRepeat: true)), .swallow)
        XCTAssertEqual(r.send(.up(4, at: 1.4)), .pass)
        XCTAssertEqual(r.send(.down(4, at: 1.5, isRepeat: true)), .pass)
    }

    // MARK: Ends and the rules changing

    func testEveryEndLeavesTheModeAndForgetsTheFates() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        XCTAssertEqual(r.arbiter.endAll(), [])
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertNil(r.arbiter.sequenceStep)
        XCTAssertTrue(r.arbiter.isIdle)
        XCTAssertEqual(r.send(.up(leader, at: 1.1)), .pass, "an end forgets every fate: an up that comes later goes on as typed")
        _ = r.send(.down(leader, at: 2.0))
        _ = r.arbiter.configure([], sequences: .none)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertFalse(r.arbiter.isArmed)
    }

    func testKeysThatMayNotWaitEndItAndTheKeyGoesOnAsTyped() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        XCTAssertEqual(r.send(.down(one, at: 1.1), canWait: false), .pass)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.fired, [])
    }

    func testARuleThatCannotRunAnyMoreEndsItAndTheKeyGoesOnAsTyped() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0)); _ = r.send(.up(leader, at: 1.02))
        r.arbiter.canFire = { _ in false }   // another app came to the front
        XCTAssertEqual(r.send(.down(one, at: 1.1)), .pass)
        XCTAssertFalse(r.arbiter.isInSequence)
        XCTAssertEqual(r.fired, [])
    }

    func testTheTimerNoticesARuleThatCannotRunAnyMore() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        r.arbiter.canFire = { _ in false }
        _ = r.timeUp(1.1)
        XCTAssertFalse(r.arbiter.isInSequence, "no key was needed")
        XCTAssertNil(r.arbiter.sequenceStep)
    }

    func testTheHintShrinksWhenOnlySomeRulesCanStillRun() {
        var r = make()
        _ = r.send(.down(leader, at: 1.0))
        XCTAssertEqual(r.arbiter.sequenceStep?.options.count, 2)
        r.arbiter.canFire = { $0 != Self.b && Self.noShortcuts($0) }
        _ = r.timeUp(1.1)
        XCTAssertEqual(r.arbiter.sequenceStep?.options.map(\.code), [one])
    }

    func testTheModeNeverWaitsLongerThanItsTimeoutWhateverTheKeysDo() {
        var r = make(timeout: 0.5)
        _ = r.send(.down(leader, at: 1.0))
        var time = 1.0
        for _ in 0..<5 {   // keys that lead on keep it alive, each only for its own half second
            time += 0.4
            _ = r.send(.down(two, at: time)); _ = r.send(.up(two, at: time + 0.01))
            if !r.arbiter.isInSequence { break }
        }
        XCTAssertFalse(r.arbiter.isInSequence, "two is not followed by two: it ended at the second")
    }

    func testNoSequenceNothingChanges() {
        var r = make([])
        XCTAssertFalse(r.arbiter.isArmed)
        XCTAssertEqual(r.send(.down(leader, at: 1.0)), .pass)
        XCTAssertEqual(r.send(.up(leader, at: 1.1)), .pass)
        XCTAssertTrue(r.arbiter.isIdle)
    }

    func testTheRecognizerIDsNameTheSequencesByNumbers() {
        let a = make().arbiter.recognizerIDs
        XCTAssertEqual(a, make().arbiter.recognizerIDs)
        XCTAssertNotEqual(a, make(timeout: 2.0).arbiter.recognizerIDs, "the time is part of what is armed")
        XCTAssertNotEqual(a, make([Self.a]).arbiter.recognizerIDs)
    }

    /// #129: a modifier of the leader whose release was missed is gone once any real key shows it up.
    func testALeaderModifierShownUpByAKeyUpIsNotHeldFromTheLeader() {
        let withCommand = Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: [.cmd]), keys: ["keycode:21"]).canonical
        var run = make([withCommand])
        let command = KeyFlags.flags(forModifierCode: 55)!
        _ = run.send(KeyEvent(code: 55, kind: .flagsChanged, flags: command, time: 1))
        XCTAssertEqual(run.send(.down(leader, at: 1.1, flags: command)), .swallow)
        _ = run.send(.up(leader, at: 1.2))  // ⌘ went up unseen
        _ = run.send(KeyEvent(code: 55, kind: .flagsChanged, flags: command, time: 1.3))
        XCTAssertEqual(run.send(.down(one, at: 1.4, flags: command)), .swallow)
        XCTAssertEqual(run.fired, [], "a new Command makes it a shortcut, not the next key")
    }

    /// #129 (checked, was right already): Hyper let go and pressed again ends the mode, it is not the Hyper of the leader.
    func testHyperPressedAgainIsNotTheHyperOfTheLeader() {
        let hyper: UInt16 = 80
        var run = make(recognizers: [HeldModifiersRecognizer(code: hyper, modifiers: [.ctrl, .opt, .shift, .cmd], tap: .nothing)])
        _ = run.send(.down(hyper, at: 1))
        _ = run.send(.down(leader + 1, at: 1.1))
        _ = run.send(.up(leader + 1, at: 1.2))
        _ = run.send(.up(hyper, at: 1.3))
        _ = run.send(.down(hyper, at: 1.4))
        _ = run.send(.down(one, at: 1.5))
        XCTAssertFalse(run.fired.contains(Self.c))
    }
}

// MARK: - The editor's warnings

final class SequenceWarningTests: XCTestCase {
    private func rule(_ name: String, _ trigger: Trigger, enabled: Bool = true) -> Rule {
        var rule = Rule(name: name, trigger: trigger, actions: [.hideFrontApp])
        rule.enabled = enabled
        return rule
    }

    private func draft(_ trigger: Trigger) -> RuleDraft {
        var draft = RuleDraft()
        draft.setTrigger(trigger)
        return draft
    }

    private func seq(_ leader: String, _ mods: [KeyModifier], _ keys: [String]) -> Trigger {
        .sequence(leader: KeyCombo(key: leader, modifiers: mods), keys: keys)
    }

    func testAPlainTypingLeaderIsWarnedAboutAndAFunctionKeyIsNot() {
        XCTAssertTrue(RuleWarnings.check(draft(seq("t", [], ["l"])), against: []).contains(.sequenceLeaderTypes))
        XCTAssertFalse(RuleWarnings.check(draft(seq("f13", [], ["l"])), against: []).contains(.sequenceLeaderTypes))
        XCTAssertFalse(RuleWarnings.check(draft(seq("w", [.ctrl, .opt, .shift, .cmd], ["l"])), against: []).contains(.sequenceLeaderTypes))
    }

    func testALeaderThatIsAnotherRulesShortcutIsWarnedAbout() {
        let other = rule("Shortcut", .keyboardShortcut(combo: KeyCombo(key: "w", modifiers: [.cmd])))
        let warnings = RuleWarnings.check(draft(seq("w", [.cmd], ["l"])), against: [other])
        XCTAssertTrue(warnings.contains(.sequenceLeaderIsShortcut(ruleID: other.id, ruleName: "Shortcut")))
        XCTAssertFalse(RuleWarnings.check(draft(seq("w", [.opt], ["l"])), against: [other]).contains { if case .sequenceLeaderIsShortcut = $0 { return true } else { return false } })
        var off = other
        off.enabled = false
        XCTAssertFalse(RuleWarnings.check(draft(seq("w", [.cmd], ["l"])), against: [off]).contains { if case .sequenceLeaderIsShortcut = $0 { return true } else { return false } })
    }

    func testAShorterSequenceShadowsALongerOneAndBothSidesAreTold() {
        let shorter = rule("Short", seq("f13", [], ["l"]))
        let longer = rule("Long", seq("f13", [], ["l", "r"]))
        XCTAssertTrue(RuleWarnings.check(draft(seq("f13", [], ["l", "r"])), against: [shorter])
            .contains(.sequenceShadowed(ruleID: shorter.id, ruleName: "Short", draftIsTheLonger: true)))
        XCTAssertTrue(RuleWarnings.check(draft(seq("f13", [], ["l"])), against: [longer])
            .contains(.sequenceShadowed(ruleID: longer.id, ruleName: "Long", draftIsTheLonger: false)))
        let unrelated = rule("Other", seq("f13", [], ["r"]))
        XCTAssertFalse(RuleWarnings.check(draft(seq("f13", [], ["l"])), against: [unrelated]).contains { if case .sequenceShadowed = $0 { return true } else { return false } })
    }

    func testAPlainLeaderOnAKeyOfHyperOrALayerIsExplained() {
        XCTAssertTrue(RuleWarnings.check(draft(seq("f13", [], ["l"])), against: [], keyHolders: [105]).contains(.sequenceLeaderIsHolder))
        XCTAssertFalse(RuleWarnings.check(draft(seq("f13", [], ["l"])), against: [], keyHolders: [107]).contains(.sequenceLeaderIsHolder))
        XCTAssertFalse(RuleWarnings.check(draft(seq("f13", [.cmd], ["l"])), against: [], keyHolders: [105]).contains(.sequenceLeaderIsHolder))
        let problems = KeyPressSettings.sequenceProblems(rules: [rule("R", seq("f13", [], ["l"]))], keyHolders: [105])
        XCTAssertEqual(problems, [SequenceProblem(ruleName: "R", key: "keycode:105")])
        XCTAssertFalse(problems[0].message.isEmpty)
    }

    func testTheSameTriggerWarningComparesTheKeyTheIndexFilesBy() {
        let byName = rule("ByName", .keyboardShortcut(combo: KeyCombo(key: "f13", modifiers: [.cmd])))
        let byCode = rule("ByCode", .keyboardShortcut(combo: KeyCombo(key: "keycode:105", modifiers: [.cmd])))
        XCTAssertEqual(RuleWarnings.conflicting(trigger: byName.trigger, scope: AppScope(only: nil, except: nil), excluding: nil, in: [byCode]).map(\.name), ["ByCode"])
        XCTAssertEqual(RuleWarnings.conflicting(trigger: byCode.trigger, scope: AppScope(only: nil, except: nil), excluding: nil, in: [byName]).map(\.name), ["ByName"])
    }

    func testBothSidesOfAShortcutAndASequenceLeaderAreWarned() {
        let shortcut = rule("Shortcut", .keyboardShortcut(combo: KeyCombo(key: "w", modifiers: [.cmd])))
        let sequence = rule("Sequence", seq("w", [.cmd], ["l"]))
        XCTAssertTrue(RuleWarnings.check(draft(sequence.trigger), against: [shortcut]).contains(.sequenceLeaderIsShortcut(ruleID: shortcut.id, ruleName: "Shortcut")))
        XCTAssertTrue(RuleWarnings.check(draft(shortcut.trigger), against: [sequence]).contains(.shortcutIsASequenceLeader(ruleID: sequence.id, ruleName: "Sequence")))
        XCTAssertTrue(RuleWarning.sequenceLeaderIsShortcut(ruleID: UUID(), ruleName: "X").message.contains("shortcut runs"), "which one works")
        XCTAssertTrue(RuleWarning.shortcutIsASequenceLeader(ruleID: UUID(), ruleName: "X").message.contains("shortcut runs"))
        // Rules for different apps do not clash.
        var elsewhere = sequence
        elsewhere.onlyInApps = ["some.other.app"]
        var here = draft(shortcut.trigger)
        here.scope = .onlyIn
        here.apps = ["test.front"]
        XCTAssertFalse(RuleWarnings.check(here, against: [elsewhere]).contains { if case .shortcutIsASequenceLeader = $0 { return true } else { return false } })
    }

    /// Every warning that names another rule because of a leader sequence (not the ones about the rule alone).
    private func pairWarnings(_ list: [RuleWarning]) -> [RuleWarning] {
        list.filter { warning in
            switch warning {
            case .sequenceLeaderIsShortcut, .shortcutIsASequenceLeader, .sequenceLeaderIsDoublePress, .doublePressIsASequenceLeader,
                 .sequenceLeaderIsInChord, .sequenceShadowed: return true
            default: return false
            }
        }
    }

    func testRulesForDifferentAppsNeverClashAndRulesForTheSameAppDoOnBothSides() {
        // Each pair, as the draft and as the existing rule: (a trigger, another trigger that a warning names it with).
        let pairs: [(String, Trigger, Trigger)] = [
            ("shortcut and leader", .keyboardShortcut(combo: KeyCombo(key: "w", modifiers: [.cmd])), seq("w", [.cmd], ["l"])),
            ("double press and plain leader", .doublePress("f13"), seq("f13", [], ["l"])),
            ("chord and plain leader", .chord("j", "f13"), seq("f13", [], ["l"])),
            ("shorter and longer sequence", seq("f13", [], ["l"]), seq("f13", [], ["l", "r"])),
        ]
        for (name, first, second) in pairs {
            for (draftTrigger, otherTrigger) in [(first, second), (second, first)] {
                var other = rule("Other", otherTrigger)
                other.onlyInApps = ["app.a"]
                func warnings(_ scope: AppScopeMode, _ apps: [String]) -> [RuleWarning] {
                    var d = draft(draftTrigger)
                    d.scope = scope
                    d.apps = apps
                    return pairWarnings(RuleWarnings.check(d, against: [other]))
                }
                XCTAssertFalse(warnings(.onlyIn, ["app.a"]).isEmpty, "\(name): the same app clashes")
                XCTAssertFalse(warnings(.anyApp, []).isEmpty, "\(name): any app includes it")
                XCTAssertFalse(warnings(.except, ["app.b"]).isEmpty, "\(name): every app but another one includes it")
                XCTAssertTrue(warnings(.onlyIn, ["app.b"]).isEmpty, "\(name): rules for different apps do not clash: \(warnings(.onlyIn, ["app.b"]))")
                XCTAssertTrue(warnings(.except, ["app.a"]).isEmpty, "\(name): not where it is excluded")
            }
        }
    }

    func testADoublePressOnAPlainLeaderIsWarnedOnBothSides() {
        let doublePress = rule("Double", .doublePress("f13"))
        let sequence = rule("Sequence", seq("f13", [], ["l"]))
        XCTAssertTrue(RuleWarnings.check(draft(sequence.trigger), against: [doublePress]).contains(.sequenceLeaderIsDoublePress(ruleID: doublePress.id, ruleName: "Double")))
        XCTAssertTrue(RuleWarnings.check(draft(doublePress.trigger), against: [sequence]).contains(.doublePressIsASequenceLeader(ruleID: sequence.id, ruleName: "Sequence")))
        let withModifier = rule("Mod", seq("f13", [.cmd], ["l"]))
        XCTAssertFalse(RuleWarnings.check(draft(doublePress.trigger), against: [withModifier]).contains { if case .doublePressIsASequenceLeader = $0 { return true } else { return false } })
    }

    func testAChordWithThePlainLeaderIsWarnedOnBothSides() {
        let chord = rule("Pair", .chord("j", "f13"))
        let sequence = rule("Sequence", seq("f13", [], ["l"]))
        XCTAssertTrue(RuleWarnings.check(draft(sequence.trigger), against: [chord]).contains(.sequenceLeaderIsInChord(ruleID: chord.id, ruleName: "Pair", draftIsTheChord: false)))
        XCTAssertTrue(RuleWarnings.check(draft(chord.trigger), against: [sequence]).contains(.sequenceLeaderIsInChord(ruleID: sequence.id, ruleName: "Sequence", draftIsTheChord: true)))
        func warned(_ trigger: Trigger, _ rules: [Rule]) -> Bool { RuleWarnings.check(draft(trigger), against: rules).contains { if case .sequenceLeaderIsInChord = $0 { return true } else { return false } } }
        XCTAssertFalse(warned(chord.trigger, [rule("Mod", seq("f13", [.cmd], ["l"]))]), "a leader with a modifier is another combination")
        XCTAssertFalse(warned(.chord("j", "k"), [sequence]), "the leader is none of its keys")
        XCTAssertFalse(warned(.chord("j", "l"), [sequence]), "a key after the leader does not matter")
        XCTAssertNotEqual(RuleWarning.sequenceLeaderIsInChord(ruleID: UUID(), ruleName: "X", draftIsTheChord: true).message,
                          RuleWarning.sequenceLeaderIsInChord(ruleID: UUID(), ruleName: "X", draftIsTheChord: false).message)
    }

    func testTheRealReasonAnUnusableSequenceNeverRunsIsGiven() {
        func reason(_ trigger: Trigger) -> [RuleWarning] { RuleWarnings.check(draft(trigger), against: []).filter { if case .sequenceUnusable = $0 { return true } else { return false } } }
        XCTAssertEqual(reason(.keySequence(leader: KeyCombo(key: "escape", modifiers: []), keys: ["l"])), [.sequenceUnusable(.escapeLeader)])
        XCTAssertEqual(reason(.keySequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l", "escape"])), [.sequenceUnusable(.escapeKey)])
        XCTAssertEqual(reason(.keySequence(leader: KeyCombo(key: "f13", modifiers: []), keys: [])), [.sequenceUnusable(.noKeys)])
        XCTAssertEqual(reason(.keySequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["a", "b", "c", "d", "e"])), [.sequenceUnusable(.tooManyKeys)])
        XCTAssertEqual(reason(.keySequence(leader: KeyCombo(key: "capslock", modifiers: []), keys: ["l"])), [.sequenceUnusable(.otherKeys)])
        XCTAssertEqual(reason(seq("f13", [], ["l"])), [], "a usable one has no such warning")
        let texts = Set([SequenceUnusable.noKeys, .tooManyKeys, .escapeLeader, .escapeKey, .otherKeys].map { RuleWarning.sequenceUnusable($0).message })
        XCTAssertEqual(texts.count, 5, "five reasons, five different texts")
        XCTAssertFalse(RuleWarnings.check(draft(.keySequence(leader: KeyCombo(key: "escape", modifiers: []), keys: ["l"])), against: []).contains(.keyPressUnusable))
    }

    func testEverySequenceRuleIsArmedWhateverTheirNumber() {
        let triggers = Set((0..<120).map { Trigger.sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["keycode:\($0 % 20 + 100)", "keycode:\($0 / 20 + 120)"]) })
        let set = KeyPressSettings().sequenceSet(triggers: triggers)
        XCTAssertEqual(set.entries.count, triggers.filter { $0.sequenceParts != nil }.count, "none is dropped silently")
        XCTAssertGreaterThan(set.entries.count, 64)
    }

    func testEveryWarningHasAMessage() {
        for warning in [RuleWarning.sequenceLeaderTypes, .sequenceLeaderIsHolder, .sequenceLeaderIsShortcut(ruleID: UUID(), ruleName: "X"), .shortcutIsASequenceLeader(ruleID: UUID(), ruleName: "X"),
                        .sequenceLeaderIsDoublePress(ruleID: UUID(), ruleName: "X"), .doublePressIsASequenceLeader(ruleID: UUID(), ruleName: "X"),
                        .sequenceShadowed(ruleID: UUID(), ruleName: "X", draftIsTheLonger: true),
                        .sequenceShadowed(ruleID: UUID(), ruleName: "X", draftIsTheLonger: false)] {
            XCTAssertFalse(warning.message.isEmpty)
        }
    }
}

private extension KeyDecision {
    var isReplace: Bool { if case .replace = self { return true } else { return false } }
}
