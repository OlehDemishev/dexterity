import XCTest
@testable import DexterityCore

/// The key arbiter (ADR-0048, #104): one decision per key, a wait with a limit, ups that follow their downs, nothing left down.
final class KeyArbiterTests: XCTestCase {
    private typealias K = KeyTest

    private func codes(_ events: [KeyEvent]) -> [String] {
        events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }
    }

    private func replaced(_ decision: KeyDecision) -> [String]? {
        if case .replace(let events) = decision { return codes(events) }
        return nil
    }

    // MARK: - Nothing armed

    func testWithNothingArmedEveryEventPassesAndNeverWaits() {
        var arbiter = KeyArbiter()
        XCTAssertFalse(arbiter.isArmed)
        for (index, event) in [KeyEvent.down(4, at: 0), .down(4, at: 0.1, isRepeat: true), .up(4, at: 0.2),
                               KeyEvent(code: 56, kind: .flagsChanged, flags: [.shift], time: 0.3),
                               KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 0.4),
                               KeyEvent(code: 9999, kind: .flagsChanged, flags: [.shift], time: 0.5)].enumerated() {
            XCTAssertEqual(arbiter.handle(event), .pass, "event \(index)")
        }
        XCTAssertNil(arbiter.deadline)
        XCTAssertTrue(arbiter.isIdle)
    }

    func testAKeyNoRecognizerWantsPassesAtOnceEvenWhenArmed() {
        var arbiter = K.arbiter()
        XCTAssertEqual(arbiter.handle(.down(4, at: 0)), .pass)
        XCTAssertNil(arbiter.deadline, "nothing waits")
        XCTAssertEqual(arbiter.handle(.up(4, at: 0.1)), .pass)
    }

    // MARK: - Tap or hold

    func testATapAloneBecomesItsReplacement() {
        var arbiter = K.arbiter()
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1)), .swallow, "it waits")
        XCTAssertEqual(try XCTUnwrap(arbiter.deadline), 1.2, accuracy: 1e-9)
        XCTAssertEqual(replaced(arbiter.handle(.up(K.tapKey, at: 1.05))), ["53d", "53u"])
        XCTAssertNil(arbiter.deadline)
        XCTAssertTrue(arbiter.isIdle)
    }

    func testAHoldWithAnotherKeyHoldsCommandUntilTheKeyComesUp() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        // The other key arrives: the held key is Command now, and the other key follows it, in that order.
        XCTAssertEqual(replaced(arbiter.handle(.down(4, at: 1.05))), ["55d", "4d"])
        XCTAssertEqual(arbiter.heldCodes, [55])
        XCTAssertEqual(arbiter.handle(.down(4, at: 1.1, isRepeat: true)), .pass, "a repeat of a passed key follows it")
        XCTAssertEqual(arbiter.handle(.up(4, at: 1.2)), .pass)
        XCTAssertEqual(replaced(arbiter.handle(.up(K.tapKey, at: 1.3))), ["55u"], "the up of the held key lets Command go")
        XCTAssertTrue(arbiter.isIdle)
    }

    func testTimeUpTypesTheWaitingKeyAndItsUpFollows() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.19)), [], "not yet")
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.2)), ["100d"])
        XCTAssertNil(arbiter.deadline)
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1.3, isRepeat: true)), .pass, "after the decision a repeat follows it")
        XCTAssertEqual(arbiter.handle(.up(K.tapKey, at: 1.4)), .pass)
    }

    func testRepeatsOfAWaitingKeyAreSwallowed() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1.05, isRepeat: true)), .swallow)
        XCTAssertEqual(arbiter.waitingCount, 1, "a repeat does not wait behind it")
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.3)), ["100d"])
    }

    func testARepeatOfAHeldKeyAfterAMatchStaysSwallowed() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        _ = arbiter.handle(.down(4, at: 1.05))
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1.1, isRepeat: true)), .swallow)
    }

    // MARK: - Order

    func testKeysTypedWhileAKeyWaitsKeepTheOrderOfTheTyping() {
        var arbiter = K.arbiter()
        // A key already down before the wait goes up while the tap key waits: its up waits behind it, in order.
        XCTAssertEqual(arbiter.handle(.down(4, at: 0.9)), .pass)
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1)), .swallow)
        XCTAssertEqual(arbiter.handle(.up(4, at: 1.05)), .swallow, "behind the waiting key")
        XCTAssertEqual(arbiter.waitingCount, 2)
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.2)), ["100d", "4u"])
    }

    func testARecognizerCannotSwallowTheUpOfAKeyThatWasTyped() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(4, at: 0.9))
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        _ = arbiter.handle(.up(4, at: 1.02))
        // The tap's match takes the up of key 4 on its way; the arbiter sends it on first: the key must not stay down.
        XCTAssertEqual(replaced(arbiter.handle(.up(K.tapKey, at: 1.05))), ["4u", "53d", "53u"])
    }

    func testADoublePressAndAKeyInBetweenAreTypedInOrder() {
        var arbiter = K.arbiter()
        XCTAssertEqual(arbiter.handle(.down(K.doubleKey, at: 1)), .swallow)
        XCTAssertEqual(arbiter.handle(.up(K.doubleKey, at: 1.05)), .swallow)
        // Another key in between ends the double press: both go on as typed, in order.
        XCTAssertEqual(replaced(arbiter.handle(.down(4, at: 1.1))), ["101d", "101u", "4d"])
        XCTAssertTrue(arbiter.isIdle)
    }

    func testADoublePressIsMatchedAndItsLastUpIsSwallowed() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.doubleKey, at: 1))
        _ = arbiter.handle(.up(K.doubleKey, at: 1.05))
        XCTAssertEqual(replaced(arbiter.handle(.down(K.doubleKey, at: 1.1))), ["6d", "6u"])
        XCTAssertEqual(arbiter.handle(.up(K.doubleKey, at: 1.15)), .swallow)
        XCTAssertTrue(arbiter.isIdle)
    }

    func testAnEventAfterTheLimitDecidesTheWaitingKeyFirst() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        // The timer was late: the up arrives at 1.5. The key was due at 1.2, so the up is no tap.
        XCTAssertEqual(replaced(arbiter.handle(.up(K.tapKey, at: 1.5))), ["100d", "100u"])
    }

    // MARK: - The limit

    func testTheLimitIsTheRecognizersOwnAndNeverOverASecond() {
        var arbiter = KeyArbiter(recognizers: [K.Patient(), K.TapOrHold()])
        _ = arbiter.handle(.down(102, at: 10))
        XCTAssertEqual(try XCTUnwrap(arbiter.deadline), 11, accuracy: 1e-9, "5 s asked, 1 s given")
        XCTAssertEqual(codes(arbiter.timeUp(now: 10.99)), [])
        XCTAssertEqual(codes(arbiter.timeUp(now: 11)), ["102d"])
        _ = arbiter.handle(.down(K.tapKey, at: 12))
        XCTAssertEqual(try XCTUnwrap(arbiter.deadline), 12.2, accuracy: 1e-9)
    }

    func testWhatWaitedBehindAKeyWaitsOnlyItsOwnTimeAfterTheOneBeforeWasDecided() {
        var arbiter = KeyArbiter(recognizers: [K.TapOrHold(), K.DoublePress()])
        // The double key waits first (0.3); a tap key arrives later while it waits? It ends the double press.
        _ = arbiter.handle(.down(K.doubleKey, at: 1))
        let decision = arbiter.handle(.down(K.tapKey, at: 1.25))
        XCTAssertEqual(replaced(decision), ["101d"], "the double key goes on as typed; the tap key now waits")
        XCTAssertEqual(arbiter.waitingCount, 1)
        XCTAssertEqual(try XCTUnwrap(arbiter.deadline), 1.45, accuracy: 1e-9, "from its own time")
    }

    // MARK: - A down's up follows its down

    func testAnUpFollowsItsDownWhateverTheArmedSetBecomes() {
        var arbiter = K.arbiter()
        // A typed key, then the set is emptied: its up still goes on.
        _ = arbiter.handle(.down(4, at: 0))
        XCTAssertEqual(arbiter.configure([]), [])
        XCTAssertEqual(arbiter.handle(.up(4, at: 0.1)), .pass)
        // A held key whose rule went away: the up still lets Command go, exactly once.
        _ = arbiter.configure([K.TapOrHold()])
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        _ = arbiter.handle(.down(4, at: 1.05))
        XCTAssertEqual(codes(arbiter.configure([])), ["55u"], "the set changed: Command is let go")
        XCTAssertEqual(arbiter.handle(.up(K.tapKey, at: 1.2)), .pass, "after an end an up goes on as typed, and no second Command up is posted")
        XCTAssertEqual(arbiter.handle(.up(4, at: 1.3)), .pass)
    }

    func testAnUpOfAKeyThatWasDownBeforeTheEngineLookedGoesOn() {
        var arbiter = K.arbiter()
        XCTAssertEqual(arbiter.handle(.up(7, at: 0)), .pass)
        XCTAssertEqual(arbiter.handle(KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: 0.1)), .pass)
    }

    func testAModifierChangeIsADownAndAnUpByItsBit() {
        var arbiter = KeyArbiter(recognizers: [K.TapOrHold()])
        let down = KeyEvent(code: 56, kind: .flagsChanged, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 0)
        let up = KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 0.1)
        XCTAssertEqual(down.isDown, true)
        XCTAssertEqual(up.isDown, false)
        XCTAssertNil(KeyEvent(code: 9999, kind: .flagsChanged, flags: [.shift], time: 0).isDown)
        XCTAssertEqual(arbiter.handle(down), .pass)
        XCTAssertEqual(arbiter.handle(up), .pass)
    }

    // MARK: - Every end

    func testEndAllLetsGoOfEveryHeldKeyOnceAndForgetsWhatWaits() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        _ = arbiter.handle(.down(4, at: 1.05))            // Command is held now
        _ = arbiter.handle(.down(K.doubleKey, at: 1.1))   // waits
        XCTAssertEqual(arbiter.waitingCount, 1)
        XCTAssertEqual(codes(arbiter.endAll()), ["55u"])
        XCTAssertEqual(arbiter.waitingCount, 0)
        XCTAssertNil(arbiter.deadline)
        XCTAssertEqual(codes(arbiter.timeUp(now: 5)), [], "a key that waited is never typed later")
        XCTAssertEqual(arbiter.endAll(), [], "a second end has nothing to do")
        XCTAssertEqual(arbiter.handle(.up(K.doubleKey, at: 1.2)), .pass, "after an end an up goes on: it is harmless, a swallowed real up would be a stuck key")
        XCTAssertEqual(arbiter.handle(.up(4, at: 1.3)), .pass)
    }

    func testEndAllStillSendsTheUpOfAKeyThatWasTypedBeforeTheWait() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(4, at: 0))           // typed, passed
        _ = arbiter.handle(.down(K.tapKey, at: 1))    // waits
        XCTAssertEqual(arbiter.handle(.up(4, at: 1.05)), .swallow)
        XCTAssertEqual(codes(arbiter.endAll()), ["4u"], "its up must not be lost, or the key stays down")
    }

    // MARK: - Fail open

    func testWhenNothingMayWaitEverythingGoesOnAndUpsStillFollow() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        // Paused: what waited is typed first, then this key, none waits.
        XCTAssertEqual(replaced(arbiter.handle(.down(4, at: 1.01), canWait: false)), ["100d", "4d"])
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1.02), canWait: false), .pass)
        XCTAssertTrue(arbiter.isIdle)
    }

    func testANonsensicalMatchFailsOpen() {
        var arbiter = KeyArbiter(recognizers: [K.Nonsense()])
        XCTAssertEqual(arbiter.handle(.down(103, at: 0)), .pass)
        XCTAssertTrue(arbiter.isIdle)
    }

    func testTooManyWaitingKeysGoOnAsTyped() {
        // A recognizer that keeps saying maybe for its key: everything typed after it piles up behind it.
        var arbiter = KeyArbiter(recognizers: [K.Patient()])
        XCTAssertEqual(arbiter.handle(.down(102, at: 0)), .swallow)
        var mostWaiting = 0
        var typedFirst: [String] = []
        for index in 1...60 {
            let decision = arbiter.handle(.down(UInt16(200 + index), at: Double(index) * 0.001))
            mostWaiting = max(mostWaiting, arbiter.waitingCount)
            XCTAssertLessThanOrEqual(arbiter.waitingCount, 32)
            if typedFirst.isEmpty, case .replace(let events) = decision { typedFirst = codes(events) }
        }
        XCTAssertEqual(mostWaiting, 32, "the queue really grew to the limit")
        XCTAssertEqual(typedFirst.first, "102d", "the oldest went on as typed, long before its second was up")
    }

    func testTheKeysOfARecognizerReplayWithTheSameResultTwice() {
        func run() -> [String] {
            var arbiter = K.arbiter()
            var world = KeyWorld()
            let events: [KeyEvent] = [.down(K.tapKey, at: 0), .down(4, at: 0.05), .up(4, at: 0.1), .up(K.tapKey, at: 0.2)]
            for event in events { world.apply(arbiter.handle(event), to: event) }
            return codes(world.log)
        }
        XCTAssertEqual(run(), run())
        XCTAssertEqual(run(), ["55d", "4d", "4u", "55u"])
    }

    // MARK: - Review fixes

    func testAnEndForgetsEveryFateSoALaterRealUpIsNeverSwallowed() {
        var arbiter = K.arbiter()
        // A key waits, the end drops it, the key goes up and down again unseen (Secure Input, sleep, disarmed), the engine is armed
        // again: the real up of that second press must go on, or the key stays down.
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        XCTAssertEqual(arbiter.endAll(), [])
        _ = arbiter.configure([])
        _ = arbiter.configure([K.TapOrHold()])
        XCTAssertEqual(arbiter.handle(.up(K.tapKey, at: 3)), .pass)
        // A key whose hold was ended: its real up goes on too.
        _ = arbiter.handle(.down(K.tapKey, at: 4))
        _ = arbiter.handle(.down(4, at: 4.05))
        XCTAssertEqual(codes(arbiter.endAll()), ["55u"])
        XCTAssertEqual(arbiter.handle(.up(K.tapKey, at: 5)), .pass)
        XCTAssertTrue(arbiter.isIdle)
    }

    func testTheUpsAnEndPostsKeepTheOtherModifiersThatAreHeld() {
        var arbiter = K.arbiter()
        let shiftDown = KeyEvent(code: 56, kind: .flagsChanged, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 0.9)
        XCTAssertEqual(arbiter.handle(shiftDown), .pass)
        _ = arbiter.handle(KeyEvent(code: K.tapKey, kind: .down, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 1))
        _ = arbiter.handle(KeyEvent(code: 4, kind: .down, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 1.05))
        let ends = arbiter.endAll()
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends[0].code, 55)
        XCTAssertEqual(ends[0].kind, .flagsChanged, "a modifier is let go with a modifier change")
        XCTAssertEqual(ends[0].isDown, false)
        XCTAssertTrue(ends[0].flags.contains(.shift), "Shift is still held")
        XCTAssertFalse(ends[0].flags.contains(.command))
    }

    func testAnEndLetsGoOfEachModifierWithTheOnesItLetGoBeforeAlreadyUp() {
        let command: KeyFlags = K.commandDown
        let option: KeyFlags = [.option, KeyFlags(rawValue: 0x20)]
        let holdCommand = K.Scripted(id: "hold-command", maxWait: 1) { window in
            guard let first = window.first, first.code == 7, first.isDown == true else { return .no }
            return .matched(KeyMatch(consumed: 1,
                                     output: [KeyEvent(code: 55, kind: .flagsChanged, flags: command, time: first.time)],
                                     release: [KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: first.time)]))
        }
        let holdOption = K.Scripted(id: "hold-option", maxWait: 1) { window in
            guard let first = window.first, first.code == 8, first.isDown == true else { return .no }
            return .matched(KeyMatch(consumed: 1,
                                     output: [KeyEvent(code: 58, kind: .flagsChanged, flags: option, time: first.time)],
                                     release: [KeyEvent(code: 58, kind: .flagsChanged, flags: [], time: first.time)]))
        }
        let waits = K.Scripted(id: "waits", maxWait: 1) { $0.first?.code == 9 ? .maybe : .no }
        var arbiter = KeyArbiter(recognizers: [holdCommand, holdOption, waits])
        _ = arbiter.handle(.down(7, at: 1.0))                                      // Command held
        _ = arbiter.handle(KeyEvent(code: 8, kind: .down, flags: command, time: 1.01))  // Option held
        XCTAssertEqual(arbiter.handle(KeyEvent(code: 9, kind: .down, flags: command.union(option), time: 1.02)), .swallow)
        XCTAssertEqual(arbiter.handle(KeyEvent(code: 7, kind: .up, flags: command.union(option), time: 1.03)), .swallow,
                       "queued behind the waiting key")
        let ends = arbiter.endAll(flags: command.union(option))
        XCTAssertEqual(ends.map(\.code), [55, 58])
        XCTAssertFalse(ends[0].flags.contains(.command))
        XCTAssertTrue(ends[0].flags.contains(.option), "Option is still held when Command goes")
        XCTAssertFalse(ends[1].flags.contains(.command), "Command was let go just before: never set again")
        XCTAssertFalse(ends[1].flags.contains(.option))
    }

    func testARecognizerThatNeverWaitsMatchesItsKeyAfterItWaitedBehindAnother() {
        let instant = K.Scripted(id: "instant", maxWait: 0) { window in
            guard let first = window.first, first.code == 104, first.isDown == true else { return .no }
            return .matched(KeyMatch(consumed: 1, output: [.down(K.zed, at: first.time), .up(K.zed, at: first.time)]))
        }
        var arbiter = KeyArbiter(recognizers: [K.Patient(maxWait: 0.2), instant])
        XCTAssertEqual(arbiter.handle(.down(102, at: 1.0)), .swallow)
        XCTAssertEqual(arbiter.handle(.down(104, at: 1.05)), .swallow, "behind the waiting key")
        let posts = arbiter.timeUp(now: 1.2)
        XCTAssertEqual(posts.map(\.code), [102, K.zed, K.zed], "102 typed, then 104 is still the instant match")
        XCTAssertTrue(arbiter.isIdle || arbiter.waitingCount == 0)
    }

    func testReleasingAModifierKeepsItsTwinAndTheGeneralBit() {
        let both: KeyFlags = [.shift, KeyFlags(rawValue: 0x2 | 0x4)]
        XCTAssertTrue(both.releasing(modifierCode: 56).contains(.shift), "right Shift is still down")
        XCTAssertFalse(both.releasing(modifierCode: 56).releasing(modifierCode: 60).contains(.shift))
        XCTAssertEqual(KeyFlags.command.releasing(modifierCode: 4), .command, "not a modifier: unchanged")
    }

    func testARecognizerWithALongerTimeOutlivesAShorterOneOnTheSameKey() {
        var arbiter = KeyArbiter(recognizers: [K.ShortChord(), K.TapOrHold()])
        XCTAssertEqual(arbiter.handle(.down(K.tapKey, at: 1)), .swallow)
        XCTAssertEqual(try XCTUnwrap(arbiter.deadline), 1.05, accuracy: 1e-9, "the earliest time one runs out")
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.05)), [], "the short one is out; the key waits for the 200 ms one")
        XCTAssertEqual(try XCTUnwrap(arbiter.deadline), 1.2, accuracy: 1e-9)
        XCTAssertEqual(replaced(arbiter.handle(.up(K.tapKey, at: 1.08))), ["53d", "53u"], "an 80 ms tap still matches")
    }

    func testTheKeyWaitsAsLongAsTheLongestRecognizerAndNoLonger() {
        var arbiter = KeyArbiter(recognizers: [K.ShortChord(), K.TapOrHold()])
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.19)), [])
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.2)), ["100d"])
    }

    func testACompleteMatchHeldBackByALongerMaybeWinsWhenTheLastOneRunsOut() {
        let long = K.Scripted(id: "long", maxWait: 0.3) { $0.first?.code == 7 ? .maybe : .no }
        let quick = K.Scripted(id: "quick", maxWait: 0.1) { window in
            guard window.first?.code == 7 else { return .no }
            if window.count >= 2 { return .matched(KeyMatch(consumed: 2, output: [.down(9, at: 0), .up(9, at: 0)])) }
            return .maybe
        }
        var arbiter = KeyArbiter(recognizers: [long, quick])
        _ = arbiter.handle(.down(7, at: 1))
        XCTAssertEqual(arbiter.handle(.up(7, at: 1.05)), .swallow, "complete, but the first recognizer can still match")
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.2)), [])
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.3)), ["9d", "9u"])
        XCTAssertTrue(arbiter.isIdle)
    }

    func testARecognizerOutOfTimeCannotCompleteAMatchWithALateKey() {
        var arbiter = KeyArbiter(recognizers: [K.ShortChord(), K.TapOrHold()])
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        // 120 ms later another key: the 200 ms hold matches, nothing of the 50 ms one is left.
        XCTAssertEqual(replaced(arbiter.handle(.down(4, at: 1.12))), ["55d", "4d"])
    }

    // MARK: - Review round 3

    /// A recognizer on key 7 that says `.maybe` for the lone down, and `match` for [down, up] (or `.maybe` if nil).
    private func seven(_ id: String, _ wait: TimeInterval, matches output: UInt16?) -> K.Scripted {
        K.Scripted(id: id, maxWait: wait) { window in
            guard window.first?.code == 7 else { return .no }
            if window.count >= 2, let output {
                return .matched(KeyMatch(consumed: 2, output: [.down(output, at: 0), .up(output, at: 0)]))
            }
            return .maybe
        }
    }

    func testACompleteMatchSurvivesAFollowUpKeyAtNormalCadence() {
        // Tap-hold (100 ms) completes on a tap; a double press (300 ms) still might. A key typed at 150 ms must not take the match away.
        var arbiter = KeyArbiter(recognizers: [seven("double", 0.3, matches: nil), seven("tap", 0.1, matches: 9)])
        _ = arbiter.handle(.down(7, at: 1))
        XCTAssertEqual(arbiter.handle(.up(7, at: 1.05)), .swallow)
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.15)), [], "the double press is still alive")
        XCTAssertEqual(arbiter.handle(.down(4, at: 1.15)), .swallow, "behind the waiting keys")
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.3)), ["9d", "9u", "4d"], "the tap matched, as it would have without the key")
    }

    func testAMatchIsHeldBackOnlyByRecognizersBeforeIt() {
        // R1 (50 ms) maybe, R2 (40 ms) matches, R3 (200 ms) maybe: at 50 ms R1 is out and R2 wins; R3 is after it and holds nothing back.
        var arbiter = KeyArbiter(recognizers: [seven("r1", 0.05, matches: nil), seven("r2", 0.04, matches: 9), seven("r3", 0.2, matches: nil)])
        _ = arbiter.handle(.down(7, at: 1))
        XCTAssertEqual(arbiter.handle(.up(7, at: 1.02)), .swallow)
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.049)), [])
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.05)), ["9d", "9u"])
    }

    func testTheSmallestIndexWinsAmongRememberedMatches() {
        let wait: (String, TimeInterval, UInt16?) -> K.Scripted = { self.seven($0, $1, matches: $2) }
        var arbiter = KeyArbiter(recognizers: [wait("r0", 0.15, nil), wait("r1", 0.3, nil), wait("r2", 0.1, 9), wait("r3", 0.2, 10)])
        _ = arbiter.handle(.down(7, at: 1))
        _ = arbiter.handle(.up(7, at: 1.05))
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.15)), [], "R1 can still match: R2 and R3 wait")
        XCTAssertEqual(codes(arbiter.timeUp(now: 1.3)), ["9d", "9u"], "R2's match, not R3's")
    }

    func testAnEndPostsTheModifiersThatAreReallyDownNotTheStaleOnes() {
        var arbiter = K.arbiter()
        let shift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        _ = arbiter.handle(KeyEvent(code: K.tapKey, kind: .down, flags: shift, time: 1))
        _ = arbiter.handle(KeyEvent(code: 4, kind: .down, flags: shift, time: 1.05))
        // Shift was let go while the tap was blind: the caller says nothing is down.
        let ends = arbiter.endAll(flags: [])
        XCTAssertEqual(ends.count, 1)
        XCTAssertFalse(ends[0].flags.contains(.shift), "no Shift that is not down")
        XCTAssertFalse(ends[0].flags.contains(.command))
    }

    func testTheReleaseAtARealUpKeepsAModifierPressedMeanwhileAndUsesTheUpsTime() {
        var arbiter = K.arbiter()
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        _ = arbiter.handle(.down(4, at: 1.05))    // Command held
        let shiftFlags: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        _ = arbiter.handle(KeyEvent(code: 56, kind: .flagsChanged, flags: shiftFlags.union(K.commandDown), time: 1.1))
        guard case .replace(let events) = arbiter.handle(KeyEvent(code: K.tapKey, kind: .up, flags: shiftFlags.union(K.commandDown), time: 1.3)) else {
            return XCTFail("the up lets Command go")
        }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].time, 1.3)
        XCTAssertTrue(events[0].flags.contains(.shift), "Shift is still down")
        XCTAssertFalse(events[0].flags.contains(.command))
    }

    func testAnUnknownModifierChangeIsNeverDropped() {
        var arbiter = K.arbiter()
        let unknown = KeyEvent(code: 9999, kind: .flagsChanged, flags: [.shift], time: 1.02)
        _ = arbiter.handle(.down(K.tapKey, at: 1))
        XCTAssertEqual(arbiter.handle(unknown), .swallow, "behind the waiting key")
        // A match that takes it on its way passes it, in order.
        guard case .replace(let events) = arbiter.handle(.up(K.tapKey, at: 1.05)) else { return XCTFail("a tap") }
        XCTAssertEqual(events.map(\.code), [9999, 53, 53])
        // An end posts it too.
        _ = arbiter.handle(.down(K.tapKey, at: 2))
        _ = arbiter.handle(unknown)
        XCTAssertEqual(arbiter.endAll().map(\.code), [9999])
    }
}
