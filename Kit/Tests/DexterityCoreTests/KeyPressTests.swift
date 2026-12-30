import XCTest
@testable import DexterityCore

/// Tap-hold, double presses and keys together (#106, ADR-0051) on the key arbiter: what is typed, what runs a rule, what stays
/// down. Timelines are written by hand with made-up times (ADR-0015); no real typing and no real key. The key codes are the
/// keyboard's (0 A, 1 S, 2 D, 38 J, 40 K, 45 N), as the recognizers see them.
final class KeyPressTests: XCTestCase {
    private let a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2, j: UInt16 = 38, k: UInt16 = 40, n: UInt16 = 45
    private let cmd: UInt16 = 55, opt: UInt16 = 58, rightCmd: UInt16 = 54

    /// An arbiter, a world that decisions are applied to, and the rules that ran.
    struct Rig {
        var arbiter: KeyArbiter
        var world = KeyWorld()
        var fired: [Trigger] = []

        init(_ recognizers: [any KeyRecognizer] = [], watchers: [ModifierDoublePressWatcher] = [], canFire: @escaping (Trigger) -> Bool = { _ in true }) {
            arbiter = KeyArbiter(recognizers: recognizers, watchers: watchers)
            arbiter.canFire = canFire
        }

        /// The timer calls at every deadline before `time`, as the engine's does.
        mutating func settle(upTo time: TimeInterval) {
            while let deadline = arbiter.deadline, deadline <= time {
                world.receive(arbiter.timeUp(now: deadline))
                fired += arbiter.takeTriggers()
            }
        }

        @discardableResult
        mutating func send(_ event: KeyEvent, canWait: Bool = true) -> KeyDecision {
            settle(upTo: event.time)
            let decision = arbiter.handle(event, canWait: canWait)
            world.apply(decision, to: event)
            fired += arbiter.takeTriggers()
            return decision
        }

        mutating func down(_ code: UInt16, _ time: TimeInterval, flags: KeyFlags = []) { send(.down(code, at: time, flags: flags)) }
        mutating func up(_ code: UInt16, _ time: TimeInterval, flags: KeyFlags = []) { send(.up(code, at: time, flags: flags)) }
        mutating func modifier(_ code: UInt16, down: Bool, _ time: TimeInterval, flags: KeyFlags) {
            send(KeyEvent(code: code, kind: .flagsChanged, flags: flags, time: time))
        }

        /// What reached the world, as "<code>d" / "<code>u".
        var typed: [String] { world.log.map { "\($0.code)\($0.isDown == true ? "d" : "u")" } }
        var flags: [UInt16: KeyFlags] {
            var result: [UInt16: KeyFlags] = [:]
            for event in world.log where event.kind == .down { result[event.code] = event.flags }
            return result
        }
    }

    private func tapHold(_ code: UInt16, _ modifiers: ModifierKeys = [.cmd], hold: TimeInterval = 0.2,
                         _ decision: TapHoldDecision = .onRelease) -> TapHoldRecognizer {
        TapHoldRecognizer(code: code, modifiers: modifiers, holdTime: hold, decision: decision)
    }

    // MARK: - Tap-hold

    /// Found by the key model (seed 14568892244071287940, round 34513). The key's up never came and an end forgot the press the
    /// key typed: a hold types nothing, so it leaves the app's key down; a tap of the key lets it go.
    func testATapLetsGoAPressThatAnEndForgot() {
        var r = Rig([tapHold(a)])
        r.down(a, 1.00)
        r.send(.down(s, at: 1.05), canWait: false)
        r.world.receive(r.arbiter.endAll(flags: []))
        r.up(s, 1.10)
        r.down(a, 2.00)
        r.up(a, 2.50)
        XCTAssertEqual(r.world.down, [a], "still down, as without Dexterity after a lost up")
        r.down(a, 3.00)
        r.up(a, 3.05)
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testATapTypesTheKey() {
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.00)
        XCTAssertEqual(rig.typed, [], "the key waits for what it will be")
        rig.up(a, 1.08)
        XCTAssertEqual(rig.typed, ["0d", "0u"])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testAKeyHeldWithAnotherKeyPressedAndLetGoIsTheModifier() {
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.00)
        rig.down(s, 1.05)
        XCTAssertEqual(rig.typed, [], "the safe default waits for the other key to come up")
        rig.up(s, 1.10)
        XCTAssertEqual(rig.typed, ["55d", "1d", "1u"], "Command goes down, then the key goes on carrying it")
        XCTAssertTrue(rig.flags[s]?.contains(.command) == true)
        rig.up(a, 1.20)
        XCTAssertEqual(rig.typed, ["55d", "1d", "1u", "55u"])
        XCTAssertTrue(rig.arbiter.isIdle)
        XCTAssertEqual(rig.world.down, [])
    }

    func testARollOfLettersStaysLetters() {
        // a down, s down, a up, s up: the safe default never takes a roll for a shortcut.
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.00)
        rig.down(s, 1.04)
        rig.up(a, 1.07)
        rig.up(s, 1.11)
        XCTAssertEqual(rig.typed, ["0d", "1d", "0u", "1u"], "nothing lost, nothing reordered")
        XCTAssertEqual(rig.world.log.compactMap { $0.flags.contains(.command) ? 1 : nil }, [])
    }

    func testTheOtherChoiceTakesTheNextPressAtOnce() {
        var rig = Rig([tapHold(a, [.cmd], hold: 0.2, .onPress)])
        rig.down(a, 1.00)
        rig.down(s, 1.04)
        XCTAssertEqual(rig.typed, ["55d", "1d"])
        rig.up(s, 1.08)
        rig.up(a, 1.12)
        XCTAssertEqual(rig.typed, ["55d", "1d", "1u", "55u"])
    }

    func testHeldAloneForTheTimeItActsAsTheModifierAndTypesNothing() {
        var rig = Rig([tapHold(a, [.cmd, .opt])])
        rig.down(a, 1.00)
        rig.send(.down(a, at: 1.10, isRepeat: true))
        rig.settle(upTo: 1.3)
        XCTAssertEqual(rig.typed, ["58d", "55d"], "the time ran out: the modifiers go down (Control, Option, Shift, Command), the key is not typed")
        rig.send(.down(a, at: 1.4, isRepeat: true))
        rig.up(a, 1.5)
        XCTAssertEqual(rig.typed, ["58d", "55d", "55u", "58u"], "and come up with the key, the last one first")
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testTheKeyHeldTypedWithAnotherPressedAfterTheTimeCarriesTheModifier() {
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.00)
        rig.settle(upTo: 1.3)
        rig.down(s, 1.4)
        rig.up(s, 1.45)
        XCTAssertEqual(rig.typed, ["55d", "1d", "1u"])
        XCTAssertTrue(rig.flags[s]?.contains(.command) == true)
        rig.up(a, 1.6)
        XCTAssertEqual(rig.typed.last, "55u")
    }

    func testEveryKeyHasItsOwnHoldTime() {
        var rig = Rig([tapHold(a, [.cmd], hold: 0.15), tapHold(s, [.opt], hold: 0.4)])
        rig.down(a, 1.0)
        rig.settle(upTo: 1.2)
        XCTAssertEqual(rig.typed, ["55d"], "a's time is up")
        rig.up(a, 1.3)
        rig.down(s, 2.0)
        rig.settle(upTo: 2.2)
        XCTAssertEqual(rig.typed, ["55d", "55u"], "s is still waiting")
        rig.up(s, 2.3)
        XCTAssertEqual(rig.typed.suffix(2), ["1d", "1u"], "s was a tap")
    }

    func testTwoTapHoldKeysHeldTogetherGiveBothModifiersToTheNextKey() {
        var rig = Rig([tapHold(a, [.cmd]), tapHold(s, [.opt])])
        rig.down(a, 1.00)
        rig.down(s, 1.02)
        rig.down(d, 1.04)
        rig.up(d, 1.08)
        XCTAssertEqual(rig.typed, ["55d", "58d", "2d", "2u"])
        let f = rig.flags[d] ?? []
        XCTAssertTrue(f.contains(.command) && f.contains(.option))
        rig.up(s, 1.10)
        rig.up(a, 1.12)
        XCTAssertEqual(Set(rig.typed.suffix(2)), ["55u", "58u"])
        XCTAssertTrue(rig.arbiter.isIdle)
        XCTAssertEqual(rig.world.down, [])
    }

    func testAKeyTypedWithAShortcutModifierDoesNotWait() {
        var rig = Rig([tapHold(a)])
        rig.modifier(cmd, down: true, 1.0, flags: [.command, KeyFlags(rawValue: 0x8)])
        XCTAssertEqual(rig.send(.down(a, at: 1.05, flags: [.command, KeyFlags(rawValue: 0x8)])), .pass, "Command-A is a shortcut: no waiting")
        XCTAssertEqual(rig.world.log.count, 2)
    }

    func testAKeyAfterTheUsersOwnModifierGoesDownIsHeld() {
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.00)
        rig.modifier(60, down: true, 1.03, flags: [.shift, KeyFlags(rawValue: 0x4)])
        XCTAssertEqual(rig.typed, ["60d", "55d"], "the user means a combination: his Shift goes on, a becomes Command")
    }

    func testAKeyPressedBeforeTheUsersModifierIsNotLost() {
        // a (tap-hold), s pressed and still down, then the user's Shift goes down: a is Command, s is typed behind it, not swallowed.
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.00)
        rig.down(s, 1.03)
        rig.modifier(60, down: true, 1.06, flags: [.shift, KeyFlags(rawValue: 0x4)])
        rig.up(s, 1.10, flags: [.shift, KeyFlags(rawValue: 0x4)])
        XCTAssertEqual(rig.typed.filter { $0 == "1d" || $0 == "1u" }, ["1d", "1u"], "s is typed once, with its up")
        XCTAssertEqual(rig.typed.first, "55d")
        XCTAssertTrue(rig.flags[s]?.contains(.command) == true)
    }

    func testTheIdChangesWithEveryParameter() {
        let base = tapHold(a).id
        XCTAssertNotEqual(base, tapHold(s).id)
        XCTAssertNotEqual(base, tapHold(a, [.opt]).id)
        XCTAssertNotEqual(base, tapHold(a, [.cmd], hold: 0.3).id)
        XCTAssertNotEqual(base, tapHold(a, [.cmd], hold: 0.2, .onPress).id)
    }

    func testEndAllLetsGoOfTheModifiersAndForgetsTheWaitingKey() {
        var rig = Rig([tapHold(a)])
        rig.down(a, 1.0)
        rig.settle(upTo: 1.3)
        XCTAssertEqual(rig.typed, ["55d"])
        rig.world.receive(rig.arbiter.endAll())
        XCTAssertEqual(rig.world.down, [])
        rig.down(s, 2.0)
        rig.down(a, 2.1)
        rig.world.receive(rig.arbiter.endAll())
        XCTAssertEqual(rig.arbiter.waitingCount, 0)
        rig.up(a, 2.2)
        rig.settle(upTo: 5)
        XCTAssertEqual(rig.world.down, [1], "s was down before the end and never typed twice; its up is the user's")
    }

    // MARK: - Keys together

    private func chord(_ window: TimeInterval = 0.05) -> ChordRecognizer {
        ChordRecognizer(first: j, second: k, window: window, trigger: .chord("j", "k"))
    }

    func testTwoKeysWithinTheWindowRunTheRuleAndAreNotTyped() {
        var rig = Rig([chord()])
        rig.down(j, 1.000)
        XCTAssertEqual(rig.typed, [])
        rig.down(k, 1.030)
        XCTAssertEqual(rig.fired, [.chord("j", "k")])
        rig.send(.down(j, at: 1.04, isRepeat: true))
        rig.up(j, 1.08)
        rig.up(k, 1.09)
        XCTAssertEqual(rig.typed, [], "both keys are swallowed with their ups")
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testTheOtherOrderIsTheSameChord() {
        var rig = Rig([chord()])
        rig.down(k, 1.000)
        rig.down(j, 1.020)
        XCTAssertEqual(rig.fired, [.chord("j", "k")])
        XCTAssertEqual(rig.typed, [])
    }

    func testOneAfterTheOtherBeyondTheWindowStaysLetters() {
        var rig = Rig([chord()])
        rig.down(j, 1.00)
        rig.down(k, 1.08)
        rig.up(j, 1.12)
        rig.up(k, 1.15)
        rig.settle(upTo: 3)
        XCTAssertEqual(rig.fired, [])
        XCTAssertEqual(rig.typed, ["38d", "40d", "38u", "40u"], "in the order typed, nothing lost")
    }

    func testTheFirstLetGoBeforeTheSecondIsTyped() {
        var rig = Rig([chord()])
        rig.down(j, 1.00)
        rig.up(j, 1.03)
        rig.down(k, 1.04)
        rig.up(k, 1.08)
        rig.settle(upTo: 3)
        XCTAssertEqual(rig.typed, ["38d", "38u", "40d", "40u"])
        XCTAssertEqual(rig.fired, [])
    }

    func testAnotherKeyBetweenIsNoChord() {
        var rig = Rig([chord()])
        rig.down(j, 1.00)
        rig.down(n, 1.02)
        rig.down(k, 1.03)
        rig.settle(upTo: 3)
        XCTAssertEqual(rig.fired, [])
        XCTAssertEqual(rig.typed, ["38d", "45d", "40d"])
    }

    func testAKeyOfNoChordNeverWaits() {
        var rig = Rig([chord()])
        XCTAssertEqual(rig.send(.down(n, at: 1.0)), .pass)
    }

    func testAChordNoRuleCanRunNowWaitsForNothing() {
        var rig = Rig([chord()], canFire: { _ in false })
        XCTAssertEqual(rig.send(.down(j, at: 1.0)), .pass, "another app in front, or the rule off: j is typed at once")
        rig.down(k, 1.01)
        XCTAssertEqual(rig.typed, ["38d", "40d"])
        XCTAssertEqual(rig.fired, [])
    }

    func testAShortcutWithAChordKeyDoesNotWait() {
        var rig = Rig([chord()])
        XCTAssertEqual(rig.send(.down(j, at: 1.0, flags: [.command])), .pass)
    }

    func testTheChordWindowIsASetting() {
        var wide = Rig([chord(0.15)])
        wide.down(j, 1.00)
        wide.down(k, 1.12)
        XCTAssertEqual(wide.fired, [.chord("j", "k")])
        XCTAssertNotEqual(chord(0.05).id, chord(0.15).id)
    }

    // MARK: - Double press of a key

    private func doublePress(_ window: TimeInterval = 0.3) -> DoublePressRecognizer {
        DoublePressRecognizer(code: 53, window: window, trigger: .doublePress("escape"))
    }

    func testTwoPressesWithinTheWindowRunTheRule() {
        var rig = Rig([doublePress()])
        rig.down(53, 1.00)
        rig.up(53, 1.05)
        XCTAssertEqual(rig.typed, [], "the first press waits for the window")
        rig.down(53, 1.20)
        XCTAssertEqual(rig.fired, [.doublePress("escape")])
        rig.send(.down(53, at: 1.25, isRepeat: true))
        rig.up(53, 1.30)
        XCTAssertEqual(rig.typed, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testOnePressIsTypedWhenTheWindowEnds() {
        var rig = Rig([doublePress()])
        rig.down(53, 1.00)
        rig.up(53, 1.05)
        rig.settle(upTo: 1.2)
        XCTAssertEqual(rig.typed, [])
        rig.settle(upTo: 1.5)
        XCTAssertEqual(rig.typed, ["53d", "53u"])
        XCTAssertEqual(rig.fired, [])
    }

    func testASecondPressTooLateIsAnotherFirstPress() {
        var rig = Rig([doublePress()])
        rig.down(53, 1.00)
        rig.up(53, 1.05)
        rig.down(53, 1.45)
        XCTAssertEqual(rig.typed, ["53d", "53u"], "the first was typed when its time was up")
        XCTAssertEqual(rig.fired, [])
        rig.up(53, 1.50)
        rig.settle(upTo: 3)
        XCTAssertEqual(rig.typed, ["53d", "53u", "53d", "53u"])
    }

    func testAnotherKeyBetweenTheTwoPressesIsNoDoublePress() {
        var rig = Rig([doublePress()])
        rig.down(53, 1.00)
        rig.up(53, 1.05)
        rig.down(n, 1.10)
        rig.up(n, 1.14)
        rig.down(53, 1.20)
        rig.up(53, 1.22)
        rig.settle(upTo: 3)
        XCTAssertEqual(rig.fired, [])
        XCTAssertEqual(rig.typed, ["53d", "53u", "45d", "45u", "53d", "53u"])
    }

    func testAKeyHeldDownIsTypedWhenTheWindowEnds() {
        var rig = Rig([doublePress()])
        rig.down(53, 1.00)
        rig.settle(upTo: 1.5)
        XCTAssertEqual(rig.typed, ["53d"])
        rig.up(53, 2.0)
        XCTAssertEqual(rig.typed, ["53d", "53u"])
    }

    func testADoublePressNoRuleCanRunNowIsTypedAtOnce() {
        var rig = Rig([doublePress()], canFire: { _ in false })
        XCTAssertEqual(rig.send(.down(53, at: 1.0)), .pass)
    }

    // MARK: - Double press of a modifier key

    private func watcher(_ modifier: KeyModifier = .cmd, _ window: TimeInterval = 0.3) -> ModifierDoublePressWatcher {
        ModifierDoublePressWatcher(modifier: modifier, window: window, trigger: .doublePress(PressedKey.name(of: modifier)))
    }

    private let cmdOn: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]

    private func press(_ rig: inout Rig, _ code: UInt16 = 55, down: TimeInterval, up: TimeInterval) {
        let on = KeyFlags.flags(forModifierCode: code) ?? []
        rig.modifier(code, down: true, down, flags: on)
        rig.modifier(code, down: false, up, flags: [])
    }

    func testTwoCommandPressesRunTheRuleAndEveryEventGoesOnAsTyped() {
        var rig = Rig(watchers: [watcher()])
        rig.modifier(cmd, down: true, 1.00, flags: cmdOn)
        XCTAssertEqual(rig.world.log.count, 1, "Command goes on at once: never held back")
        rig.modifier(cmd, down: false, 1.06, flags: [])
        rig.modifier(cmd, down: true, 1.16, flags: cmdOn)
        XCTAssertEqual(rig.fired, [])
        rig.modifier(cmd, down: false, 1.22, flags: [])
        XCTAssertEqual(rig.fired, [.doublePress("command")])
        XCTAssertEqual(rig.typed, ["55d", "55u", "55d", "55u"], "all four reached the app, in order")
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testEitherSideCounts() {
        var rig = Rig(watchers: [watcher()])
        press(&rig, 55, down: 1.00, up: 1.05)
        press(&rig, rightCmd, down: 1.15, up: 1.20)
        XCTAssertEqual(rig.fired, [.doublePress("command")])
    }

    func testAKeyBetweenTheTwoPressesStartsOver() {
        var rig = Rig(watchers: [watcher()])
        press(&rig, down: 1.00, up: 1.05)
        rig.down(n, 1.08)
        rig.up(n, 1.10)
        press(&rig, down: 1.15, up: 1.20)
        XCTAssertEqual(rig.fired, [])
    }

    func testASecondPressHeldLongIsNoDoublePress() {
        // Command, Command held for a shortcut: not a double press.
        var rig = Rig(watchers: [watcher()])
        press(&rig, down: 1.00, up: 1.05)
        rig.modifier(cmd, down: true, 1.10, flags: cmdOn)
        rig.down(n, 1.20, flags: cmdOn)
        rig.up(n, 1.25, flags: cmdOn)
        rig.modifier(cmd, down: false, 1.30, flags: [])
        XCTAssertEqual(rig.fired, [])
    }

    func testTooSlowIsNoDoublePressButTheSecondPressCanBeTheFirstOfOne() {
        var rig = Rig(watchers: [watcher()])
        press(&rig, down: 1.00, up: 1.05)
        press(&rig, down: 1.50, up: 1.55)
        XCTAssertEqual(rig.fired, [])
        press(&rig, down: 1.65, up: 1.70)
        XCTAssertEqual(rig.fired, [.doublePress("command")])
    }

    func testAnotherModifierDownMeansNoDoublePress() {
        var rig = Rig(watchers: [watcher()])
        press(&rig, down: 1.00, up: 1.05)
        rig.modifier(56, down: true, 1.08, flags: [.shift, KeyFlags(rawValue: 0x2)])
        rig.modifier(cmd, down: true, 1.10, flags: [.shift, KeyFlags(rawValue: 0x2), .command, KeyFlags(rawValue: 0x8)])
        rig.modifier(cmd, down: false, 1.14, flags: [.shift, KeyFlags(rawValue: 0x2)])
        XCTAssertEqual(rig.fired, [])
    }

    func testWhileKeysMayNotWaitTheWatcherSeesNothing() {
        var rig = Rig(watchers: [watcher()])
        rig.send(KeyEvent(code: cmd, kind: .flagsChanged, flags: cmdOn, time: 1.0), canWait: false)
        rig.send(KeyEvent(code: cmd, kind: .flagsChanged, flags: [], time: 1.05), canWait: false)
        rig.modifier(cmd, down: true, 1.10, flags: cmdOn)
        rig.modifier(cmd, down: false, 1.15, flags: [])
        XCTAssertEqual(rig.fired, [], "the first press was not seen (paused)")
    }

    func testAnEndForgetsAPressInProgress() {
        var rig = Rig(watchers: [watcher()])
        press(&rig, down: 1.00, up: 1.05)
        rig.world.receive(rig.arbiter.endAll())
        press(&rig, down: 1.10, up: 1.15)
        XCTAssertEqual(rig.fired, [])
    }

    func testTheWatcherAloneArmsTheArbiterAndHoldsNothing() {
        let rig = Rig(watchers: [watcher()])
        XCTAssertTrue(rig.arbiter.isArmed)
        XCTAssertEqual(rig.arbiter.recognizerIDs, [watcher().id])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    // MARK: - Precedence

    func testAChordBeatsTheTapHoldOfItsKey() {
        let set: [any KeyRecognizer] = [chord(), tapHold(j)]
        var rig = Rig(set)
        rig.down(j, 1.00)
        rig.down(k, 1.03)
        XCTAssertEqual(rig.fired, [.chord("j", "k")])
        XCTAssertEqual(rig.typed, [])
    }

    func testWithTheChordTooSlowTheTapHoldDecides() {
        var rig = Rig([chord(), tapHold(j)])
        rig.down(j, 1.00)
        rig.down(n, 1.08)
        rig.up(n, 1.12)
        rig.up(j, 1.15)
        XCTAssertEqual(rig.fired, [])
        XCTAssertEqual(rig.typed, ["55d", "45d", "45u", "55u"], "held with another key: j is Command")
    }

    func testADoublePressBeatsTheTapHoldOfItsKey() {
        var rig = Rig([DoublePressRecognizer(code: s, window: 0.3, trigger: .doublePress("s")), tapHold(s)])
        rig.down(s, 1.00)
        rig.up(s, 1.05)
        rig.down(s, 1.15)
        XCTAssertEqual(rig.fired, [.doublePress("s")])
        XCTAssertEqual(rig.typed, [])
    }

    func testEveryEndLeavesNothingDownWhateverWasHeld() {
        var rig = Rig([chord(), tapHold(a, [.cmd, .opt]), tapHold(s, [.shift])], watchers: [watcher()])
        rig.down(a, 1.00)
        rig.down(s, 1.02)
        rig.settle(upTo: 1.5)
        XCTAssertFalse(rig.arbiter.heldCodes.isEmpty)
        rig.world.receive(rig.arbiter.endAll())
        XCTAssertTrue(rig.arbiter.heldCodes.isEmpty)
        XCTAssertEqual(rig.world.down, [], "both were modifiers: nothing was typed, nothing is down")
        rig.up(s, 2.0)
        rig.up(a, 2.1)
        XCTAssertEqual(rig.world.down, [])
        XCTAssertEqual(rig.world.kindViolations, [])
    }
}
