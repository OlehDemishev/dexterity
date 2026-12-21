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
        XCTAssertEqual(arbiter.handle(.up(K.tapKey, at: 1.2)), .swallow, "the hold was ended: its up is swallowed, no second Command up")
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
        XCTAssertEqual(arbiter.handle(.up(K.doubleKey, at: 1.2)), .swallow, "the up of a key that was dropped is dropped")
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
        var arbiter = KeyArbiter(recognizers: [K.TapOrHold()])
        _ = arbiter.handle(.down(K.tapKey, at: 0))
        var posted = 0
        for index in 1...60 {
            let time = Double(index) * 0.001
            switch arbiter.handle(.down(UInt16(200 + index), at: time)) {
            case .replace(let events): posted += events.count
            default: break
            }
        }
        XCTAssertLessThanOrEqual(arbiter.waitingCount, 33)
        XCTAssertGreaterThan(posted + arbiter.waitingCount, 0)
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
}
