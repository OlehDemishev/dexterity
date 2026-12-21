import XCTest
@testable import DexterityCore

/// Cross-review of #106 (round 1): Hyper, Super and held tap-hold modifiers with double presses and chords, stacked tap-hold keys,
/// a modifier double press in the wrong app, keys that send no key down, a second key still down when the hold time ends, and
/// the smaller things. Hand-written timelines (ADR-0015). Key codes: 0 A, 1 S, 6 Z, 38 J, 40 K, 53 Escape, 55 Command, 105 Hyper.
final class KeyPressReviewTests: XCTestCase {
    private typealias Rig = KeyPressTests.Rig
    private let a: UInt16 = 0, s: UInt16 = 1, z: UInt16 = 6, j: UInt16 = 38, k: UInt16 = 40, escape: UInt16 = 53
    private let hyperCode: UInt16 = 105
    private let all: KeyFlags = [.control, .option, .shift, .command]

    private func tapHold(_ code: UInt16, _ modifiers: ModifierKeys, _ decision: TapHoldDecision = .onRelease) -> TapHoldRecognizer {
        TapHoldRecognizer(code: code, modifiers: modifiers, holdTime: 0.2, decision: decision)
    }

    private var hyper: HeldModifiersRecognizer {
        HeldModifiersRecognizer(code: hyperCode, modifiers: [.ctrl, .opt, .shift, .cmd], tap: .nothing, holdTime: 0.5)
    }

    // MARK: - 1. Held modifiers make a key a shortcut

    func testHyperEscapeIsNotTheStartOfADoublePress() {
        var rig = Rig([hyper, DoublePressRecognizer(code: escape, window: 0.3, trigger: .doublePress("escape"))])
        rig.down(hyperCode, 1.00)
        rig.down(escape, 1.05)
        XCTAssertEqual(rig.typed.suffix(1), ["53d"], "goes on at once, not 0.3 s late")
        XCTAssertEqual(rig.flags[escape]?.intersection(all), all, "with the Hyper modifiers")
        rig.up(escape, 1.10)
        rig.up(hyperCode, 1.15)
        rig.settle(upTo: 2)
        XCTAssertEqual(rig.fired, [])
        XCTAssertEqual(rig.world.down, [])
    }

    func testHyperEscapeTwiceIsTwoShortcutsNotADoublePress() {
        var rig = Rig([hyper, DoublePressRecognizer(code: escape, window: 0.3, trigger: .doublePress("escape"))])
        rig.down(hyperCode, 1.00)
        rig.down(escape, 1.05)
        rig.up(escape, 1.10)
        rig.down(escape, 1.15)
        rig.up(escape, 1.20)
        rig.up(hyperCode, 1.25)
        rig.settle(upTo: 2)
        XCTAssertEqual(rig.fired, [], "the rule for a plain double Escape does not run")
        XCTAssertEqual(rig.world.log.filter { $0.code == escape && $0.kind == .down }.map { $0.flags.intersection(all) }, [all, all], "both with the modifiers")
        XCTAssertEqual(rig.world.down, [])
    }

    func testASecondPressWithHeldModifiersDoesNotCompleteADoublePress() {
        // The first Escape is plain and waits; Hyper is then held and the second Escape comes with it.
        var rig = Rig([hyper, DoublePressRecognizer(code: escape, window: 0.3, trigger: .doublePress("escape"))])
        rig.down(escape, 1.00)
        rig.up(escape, 1.04)
        rig.down(hyperCode, 1.08)
        rig.down(escape, 1.12)
        rig.up(escape, 1.16)
        rig.up(hyperCode, 1.20)
        rig.settle(upTo: 2)
        XCTAssertEqual(rig.fired, [])
        XCTAssertEqual(rig.world.log.filter { $0.code == escape && $0.kind == .down }.map { $0.flags.intersection(all) }, [[], all])
    }

    func testAHeldTapHoldCommandMakesJKAShortcutNotAChord() {
        let chord = ChordRecognizer(first: j, second: k, window: 0.05, trigger: .chord("j", "k"))
        var rig = Rig([chord, tapHold(3, [.cmd])])
        rig.down(3, 1.00)
        rig.down(j, 1.02)
        rig.down(k, 1.04)
        rig.up(k, 1.05)
        rig.up(j, 1.08)
        rig.up(3, 1.12)
        rig.settle(upTo: 2)
        XCTAssertEqual(rig.fired, [], "⌘J and ⌘K are shortcuts: the chord's rule does not run")
        XCTAssertTrue(rig.typed.contains("38d") && rig.typed.contains("40d"), "both typed: \(rig.typed)")
        XCTAssertEqual(rig.flags[j]?.contains(.command), true)
        XCTAssertEqual(rig.flags[k]?.contains(.command), true)
        XCTAssertEqual(rig.world.down, [])
    }

    // MARK: - 2. Tap-hold keys stack

    func testASecondTapHoldKeyStacksOnTheFirstThatActs() {
        // a = ⌘, s = ⇧. a has acted (hold time), so macOS shows ⌘ on every later event: s and z come with it.
        let command = KeyFlags.flags(forModifierCode: 55)!
        var rig = Rig([tapHold(a, [.cmd]), tapHold(s, [.shift])])
        rig.down(a, 1.00)
        rig.settle(upTo: 1.25)
        XCTAssertEqual(rig.typed, ["55d"], "a acted")
        rig.down(s, 1.30, flags: command)
        rig.down(z, 1.34, flags: command)
        rig.up(z, 1.38, flags: command)
        rig.up(s, 1.42, flags: command)
        rig.up(a, 1.50)
        rig.settle(upTo: 2)
        XCTAssertFalse(rig.typed.contains("1d"), "s was not typed as a letter: \(rig.typed)")
        XCTAssertEqual(rig.flags[z]?.intersection([.command, .shift]), [.command, .shift], "⌘⇧Z")
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testARealCommandStillMakesAKeyAShortcutAtOnce() {
        // The user's own ⌘ (held is empty): ⌘S is typed at once, the tap-hold key does not wait.
        var rig = Rig([tapHold(s, [.shift])])
        rig.down(s, 1.00, flags: KeyFlags.flags(forModifierCode: 55)!)
        XCTAssertEqual(rig.typed, ["1d"])
    }

    // MARK: - 3. A press where the rule does not work does not count

    private final class Switch { var on = false }

    func testAPressInAnotherAppNeverCountsTowardsADoublePress() {
        let flag = Switch()
        let trigger = Trigger.doublePress("command")
        var rig = Rig(watchers: [ModifierDoublePressWatcher(modifier: .cmd, window: 0.3, trigger: trigger)], canFire: { _ in flag.on })
        let cmd = KeyFlags.flags(forModifierCode: 55)!
        // One tap in app A (the rule works only in B).
        rig.modifier(55, down: true, 1.00, flags: cmd)
        rig.modifier(55, down: false, 1.05, flags: [])
        // The app in front changes, then one tap in B.
        flag.on = true
        rig.modifier(55, down: true, 1.12, flags: cmd)
        rig.modifier(55, down: false, 1.17, flags: [])
        XCTAssertEqual(rig.fired, [], "one press in B is no double press")
        // Two taps in B do run it.
        rig.modifier(55, down: true, 1.22, flags: cmd)
        rig.modifier(55, down: false, 1.27, flags: [])
        XCTAssertEqual(rig.fired, [trigger])
    }

    /// Waits for a second key for 0.5 s, whatever comes (an earlier recognizer that is still alive).
    private struct Patient: KeyRecognizer {
        let id = "patient-test"
        var maxWait: TimeInterval { 0.5 }
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict { window.first?.code == 38 ? .maybe : .no }
    }

    func testAMatchHeldBackByAnEarlierRecognizerDoesNotRunARuleThatCannotRunWhenItIsCommitted() {
        let flag = Switch()
        flag.on = true
        let chord = Trigger.chord("j", "k")
        var rig = Rig([Patient(), ChordRecognizer(first: j, second: k, window: 0.05, trigger: chord)], canFire: { _ in flag.on })
        rig.down(j, 1.00)
        rig.down(k, 1.02)
        XCTAssertEqual(rig.typed, [], "the chord matched but waits behind the earlier recognizer")
        flag.on = false  // the app in front changed meanwhile
        rig.settle(upTo: 2)
        XCTAssertEqual(rig.fired, [], "the rule cannot run now: it is not run")
        XCTAssertEqual(rig.typed, ["38d", "40d"], "both keys are typed, in order, none lost")
    }

    // MARK: - 4. Keys that send no key down are never armed

    func testCapsLockAndFnAreNoKeysToWaitFor() {
        for name in ["capslock", "keycode:57", "keycode:63"] {
            XCTAssertFalse(Trigger.doublePress(name).hasUsableKeys, name)
            XCTAssertFalse(Trigger.chord(name, "a").hasUsableKeys, name)
            XCTAssertFalse(Trigger.chord("a", name).hasUsableKeys, name)
            let triggers: Set<Trigger> = [.doublePress(name), .chord(name, "a")]
            XCTAssertEqual(KeyPressSettings().recognizers(triggers: triggers).count, 0, name)
            XCTAssertEqual(KeyPressSettings().watchers(triggers: triggers).count, 0, name)
            let rule = Rule(name: "r", trigger: .chord(name, "a"), actions: [.hideFrontApp])
            XCTAssertFalse(rule.isWellFormed, name)
            XCTAssertEqual(RuleIndex(rules: [rule], excludedApps: []).activeTriggers, [], name)
            let problems = KeyPressSettings(tapHold: [TapHoldKey(key: name, modifiers: [.cmd])]).problems(remaps: [], holders: [])
            XCTAssertEqual(problems.map(\.reason), [.notOrdinaryKey], name)
        }
    }

    func testTheEditorSaysWhyAKeyRuleNeverRuns() {
        var draft = RuleDraft()
        draft.setTrigger(.chord("capslock", "a"))
        XCTAssertTrue(RuleWarnings.check(draft, against: []).contains(.keyPressUnusable))
        draft.setTrigger(.chord("j", "k"))
        XCTAssertFalse(RuleWarnings.check(draft, against: []).contains(.keyPressUnusable))
        draft.setTrigger(.doublePress("keycode:63"))
        XCTAssertTrue(RuleWarnings.check(draft, against: []).contains(.keyPressUnusable))
        XCTAssertFalse(RuleWarning.keyPressUnusable.message.isEmpty)
    }

    // MARK: - 5. A second key still down when the hold time ends

    func testASecondKeyStillDownWhenTheHoldTimeEndsIsNotLost() {
        var rig = Rig([tapHold(4, [.cmd])])
        rig.down(4, 1.00)
        rig.down(5, 1.10)
        rig.settle(upTo: 1.22)
        XCTAssertEqual(rig.typed, ["55d", "5d"], "the hold decided: ⌘ down, then 5 goes on")
        XCTAssertEqual(rig.world.log.last?.flags.contains(.command), true, "carrying ⌘")
        rig.up(5, 1.25)
        rig.up(4, 1.30)
        XCTAssertEqual(rig.typed, ["55d", "5d", "5u", "55u"], "5 is neither lost nor typed twice")
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    // MARK: - 7. The smaller things

    func testTwoSpellingsOfOneKeyAreOneTapHoldKey() {
        let settings = KeyPressSettings(tapHold: [TapHoldKey(key: "escape", modifiers: [.cmd]), TapHoldKey(key: "keycode:53", modifiers: [.opt])])
        XCTAssertEqual(settings.problems(remaps: [], holders: []), [.init(key: "keycode:53", reason: .duplicateKey)])
        XCTAssertEqual(settings.effective(remaps: [], holders: []).tapHold.map(\.key), ["escape"])
        XCTAssertFalse(KeyPressSettings.Problem(key: "keycode:53", reason: .duplicateKey).message.isEmpty)
    }

    func testAddingKeysReachesEveryOneOfThem() {
        var settings = KeyPressSettings()
        var added: [String] = []
        while settings.tapHold.count < KeyPressSettings.maxKeys {
            guard let key = settings.nextFreeTapHoldKey() else { return XCTFail("ran out after \(settings.tapHold.count)") }
            added.append(key)
            settings = KeyPressSettings(tapHold: settings.tapHold + [TapHoldKey(key: key, modifiers: [.ctrl])])
            XCTAssertEqual(settings.tapHold.count, added.count, "\(key) was refused as a duplicate")
        }
        XCTAssertEqual(added.prefix(8).map { $0 }, ["a", "s", "d", "f", "j", "k", "l", "semicolon"], "the home row first")
        XCTAssertEqual(Set(added).count, KeyPressSettings.maxKeys)
        // An alias counts as used.
        XCTAssertNotEqual(KeyPressSettings(tapHold: [TapHoldKey(key: "keycode:0", modifiers: [.ctrl])]).nextFreeTapHoldKey(), "a")
    }

    func testEveryKeyThePickersOfferHasAHIDUsage() {
        for name in KeyPressSettings.tapHoldKeys + SuperSettings.tapKeys {
            XCTAssertNotNil(HIDKeyRemap.usage(forKeyName: name), "\(name): a key remap of it would not be found")
            XCTAssertNotNil(KeyCodes.code(for: name), name)
        }
        XCTAssertEqual(HIDKeyRemap.usage(forKeyName: "semicolon"), 0x33)
        XCTAssertEqual(HIDKeyRemap.usage(forKeyName: "f1"), 0x3A)
        XCTAssertEqual(HIDKeyRemap.usage(forKeyName: "f12"), 0x45)
        // A remap of the key is found for punctuation too.
        let problems = KeyPressSettings(tapHold: [TapHoldKey(key: "semicolon", modifiers: [.cmd])])
            .problems(remaps: [KeyRemap(fromUsage: 0x33, toUsage: 0x04)], holders: [])
        XCTAssertEqual(problems.map(\.reason), [.keyRemapped])
    }

    func testAModifierTheUserPressesLaterNeverSeedsTheFlagsOfEarlierEvents() {
        // Scenario A: F = ⌘ (on release). F, J, then the user's Shift. ⌘ goes down without Shift, J carries ⌘ only, then Shift.
        let shift = KeyFlags.flags(forModifierCode: 56)!
        var rig = Rig([tapHold(3, [.cmd])])
        rig.down(3, 1.00)
        rig.down(j, 1.05)
        rig.modifier(56, down: true, 1.10, flags: shift)
        rig.up(j, 1.14, flags: shift)
        rig.modifier(56, down: false, 1.18, flags: [])
        rig.up(3, 1.22)
        rig.settle(upTo: 2)
        XCTAssertEqual(Array(rig.typed.prefix(3)), ["55d", "38d", "56d"], "⌘, then J, then the user's Shift: \(rig.typed)")
        let log = rig.world.log
        XCTAssertFalse(log[0].flags.contains(.shift), "⌘ went down when no Shift was down")
        XCTAssertTrue(log[1].flags.contains(.command))
        XCTAssertFalse(log[1].flags.contains(.shift), "J carries ⌘ only: the Shift was not down yet")
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testTheSameModifierPressedLaterIsPostedForTheHoldAndNothingSticks() {
        // Scenario B, decided: F = ⇧ (on release). F, J, then the user's own Shift. The hold puts ⇧ down before J, so J carries ⇧ only
        // because a ⇧ really is down when it goes out. The user's own Shift down is then a no-op for the world, and the world is
        // clean whichever of Shift and F is let go first.
        let shift = KeyFlags.flags(forModifierCode: 56)!
        for shiftFirst in [true, false] {
            var rig = Rig([tapHold(3, [.shift])])
            rig.down(3, 1.00)
            rig.down(j, 1.05)
            rig.modifier(56, down: true, 1.10, flags: shift)
            rig.up(j, 1.14, flags: shift)
            if shiftFirst {
                rig.modifier(56, down: false, 1.18, flags: [])
                rig.up(3, 1.22)
            } else {
                rig.up(3, 1.18, flags: shift)
                rig.modifier(56, down: false, 1.22, flags: [])
            }
            rig.settle(upTo: 2)
            XCTAssertEqual(Array(rig.typed.prefix(2)), ["56d", "38d"], "⇧ is down before J: \(rig.typed)")
            XCTAssertTrue(rig.world.log[1].flags.contains(.shift))
            XCTAssertEqual(rig.world.down, [], "nothing is left down (shift first: \(shiftFirst)): \(rig.typed)")
            XCTAssertTrue(rig.arbiter.isIdle)
            XCTAssertEqual(rig.world.kindViolations, [])
        }
    }

    func testAHoldThatPostedNothingIsNotIdle() {
        // The user's Shift is already down: the hold has nothing to put down, but it still carries ⇧ onto every key until F comes up.
        let shift = KeyFlags.flags(forModifierCode: 56)!
        var rig = Rig([tapHold(3, [.shift])])
        rig.modifier(56, down: true, 0.90, flags: shift)
        rig.down(3, 1.00, flags: shift)
        rig.down(j, 1.05, flags: shift)
        rig.up(j, 1.10, flags: shift)
        XCTAssertFalse(rig.arbiter.heldModifierFlags.isEmpty, "the hold carries")
        XCTAssertFalse(rig.arbiter.isIdle, "so it is not idle: an end must reach it")
        _ = rig.arbiter.endAll(flags: shift)
        XCTAssertTrue(rig.arbiter.heldModifierFlags.isEmpty)
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testAnUnknownKeyOfTheFileHasARowOfItsOwnInThePicker() {
        let known = KeyPressSettings.tapHoldKeys
        XCTAssertEqual(KeyPressSettings.tapHoldKeyChoices(including: "a"), known, "a listed key adds nothing")
        XCTAssertEqual(KeyPressSettings.tapHoldKeyChoices(including: ""), known)
        XCTAssertEqual(KeyPressSettings.tapHoldKeyChoices(including: "bogus"), known + ["bogus"], "tagged with the file's value")
        XCTAssertEqual(KeyPressSettings.tapHoldKeyChoices(including: "command"), known + ["command"])
        XCTAssertFalse(KeyPressSettings.isKnownKey("bogus"))
        XCTAssertFalse(KeyPressSettings.isKnownKey("command"))
        XCTAssertTrue(KeyPressSettings.isKnownKey("keycode:53"))
        XCTAssertTrue(KeyPressSettings.isKnownKey("a"))
        // A known key that is not in the list (a navigation key) also stays in it.
        XCTAssertEqual(KeyPressSettings.tapHoldKeyChoices(including: "left"), known + ["left"])
    }

    func testTheSameTriggerInAnotherSpellingArmsOnce() {
        let settings = KeyPressSettings()
        let two: Set<Trigger> = [.keyChord(keys: ["j", "k"]), .keyChord(keys: ["k", "j"]), .keyDoublePress(key: "cmd"),
                                 .keyDoublePress(key: "command"), .keyDoublePress(key: "Escape"), .keyDoublePress(key: "escape")]
        XCTAssertEqual(settings.recognizers(triggers: two).map(\.id).count, 2, "one chord, one double press")
        XCTAssertEqual(Set(settings.recognizers(triggers: two).map(\.id)).count, 2)
        XCTAssertEqual(settings.watchers(triggers: two).count, 1)
    }

    func testTheTapHoldRowsRemoveButtonIsTranslated() throws {
        // "Remove %@" is one text of the app's catalog shared by every minus button; it has a comment and all six languages.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("App/Resources/Localizable.xcstrings"))
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
        let entry = try XCTUnwrap(strings["Remove %@"])
        XCTAssertFalse((entry["comment"] as? String ?? "").isEmpty)
        XCTAssertEqual(Set((entry["localizations"] as? [String: Any] ?? [:]).keys), ["de", "fr", "uk", "pl", "es", "ru"])
    }
}
