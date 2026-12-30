import XCTest
@testable import DexterityCore

/// Round 2 of the review of #105: what the modifiers Dexterity holds for the user do to the keys that wait, to the user's own
/// modifier changes, and to modifiers the user holds himself. Timelines by hand with made-up times (ADR-0015).
final class HyperSuperReviewTests: XCTestCase {
    private typealias K = KeyTest
    private let hyper = K.hyperKey, superKey = K.superKey
    private let leftShift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
    private let allFour: KeyFlags = [.control, .option, .shift, .command]

    private func tokens(_ events: [KeyEvent]) -> [String] { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" } }

    /// An arbiter, a world, and a way to feed events in and see what the tap would send on.
    private struct Rig {
        var arbiter: KeyArbiter
        var world = KeyWorld()
        var sent: [KeyEvent] = []
        init(_ recognizers: [any KeyRecognizer]) { arbiter = KeyArbiter(recognizers: recognizers) }
        @discardableResult
        mutating func give(_ event: KeyEvent, ordinaryDown: Bool = false, timers: TimeInterval? = nil) -> KeyDecision {
            if let timers { receive(arbiter.timeUp(now: timers)) }
            let decision = arbiter.handle(event, ordinaryDown: ordinaryDown)
            switch decision {
            case .pass: receive([event])
            case .swallow: break
            case .replace(let events): receive(events)
            case .passAfter(let events, let flags):
                var carried = event
                carried.flags.formUnion(flags)
                receive(events + [carried])
            }
            return decision
        }
        mutating func receive(_ events: [KeyEvent]) {
            sent += events
            world.receive(events)
        }
        func first(_ code: UInt16, _ kind: KeyEvent.Kind) -> KeyEvent? { sent.first { $0.code == code && $0.kind == kind } }
    }

    // MARK: - 1. A key that stays ordinary is not a candidate, the others keep their fate

    func testAListedSuperKeyDoesNotFlushAWaitingHyper() {
        var rig = Rig([K.hyper(tap: .nothing), K.superKey(tap: .nothing)])
        XCTAssertEqual(rig.give(.down(hyper, at: 1.0)), .swallow)
        // Super's key in an app where it stays ordinary: it is the key that decides Hyper.
        rig.give(.down(superKey, at: 1.05), ordinaryDown: true)
        XCTAssertEqual(tokens(rig.sent), ["59d", "58d", "56d", "55d", "105d"], "Hyper took hold, then F13 went on; no F19 reached the app")
        XCTAssertNil(rig.first(hyper, .down))
        XCTAssertTrue(rig.first(superKey, .down)!.flags.contains(allFour), "the key carries Hyper's modifiers")
        rig.give(.up(superKey, at: 1.1))
        rig.give(.up(hyper, at: 1.2))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testAnOrdinaryKeyWithNothingBeforeItGoesOnAtOnce() {
        var rig = Rig([K.superKey(tap: .nothing)])
        XCTAssertEqual(rig.give(.down(superKey, at: 1.0), ordinaryDown: true), .pass, "nothing waits for it")
        XCTAssertEqual(rig.give(.up(superKey, at: 1.1)), .pass)
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    // MARK: - 2. A held modifier never changes what an event is, and is added only when the key goes on

    func testALeftModifierLetGoWhileHyperIsHeldStaysAnUp() {
        var rig = Rig([K.hyper(tap: .nothing), K.superKey(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))                 // Hyper takes hold
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 1.1))
        rig.give(.down(superKey, at: 1.15))          // Super waits
        let up = KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.2)
        rig.give(up)
        rig.give(.down(5, at: 1.25))                 // decides Super
        XCTAssertEqual(rig.sent.filter { $0.code == 56 && $0.time == 1.2 }.map(\.isDown), [false], "the user's Shift up is still an up")
        XCTAssertEqual(rig.world.kindViolations, [])
        rig.give(.up(5, at: 1.3))
        rig.give(.up(superKey, at: 1.35))
        rig.give(.up(4, at: 1.36))
        rig.give(.up(hyper, at: 1.4))
        XCTAssertEqual(rig.world.down, [], "nothing is left down, the Shift fate was kept for its up")
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testAKeyTypedAfterHyperIsLetGoDoesNotCarryItsModifiers() {
        // Another recognizer's key waits behind; Hyper is let go; a key typed after that must carry nothing of Hyper's.
        var rig = Rig([K.hyper(tap: .nothing), K.TapOrHold()])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.up(4, at: 1.05))
        rig.give(.down(K.tapKey, at: 1.1))           // waits
        rig.give(.up(hyper, at: 1.12))               // queued behind it
        rig.give(.down(5, at: 1.15))                 // not yet decided when it arrives
        let five = rig.sent.last { $0.code == 5 && $0.kind == .down }
        XCTAssertNotNil(five)
        XCTAssertEqual(five?.flags.intersection(allFour), [], "Hyper was let go before this key went on")
        XCTAssertEqual(rig.sent.filter { $0.code == 59 && $0.isDown == false }.count, 1)
        let upIndex = rig.sent.lastIndex { $0.code == 59 && $0.isDown == false }!
        let fiveIndex = rig.sent.lastIndex { $0.code == 5 && $0.kind == .down }!
        XCTAssertLessThan(upIndex, fiveIndex)
    }

    func testSuperTakesHoldAfterHyperWasLetGoBehindItInTheOrderItCame() {
        var rig = Rig([K.hyper(tap: .nothing), K.superKey(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.up(4, at: 1.03))
        rig.give(.down(superKey, at: 1.1))           // waits
        rig.give(.up(hyper, at: 1.12))               // queued behind it
        rig.give(.down(5, at: 1.15))                 // Hyper's up is decided first, then Super takes hold
        let five = rig.sent.last { $0.code == 5 && $0.kind == .down }!
        XCTAssertTrue(five.flags.contains([.control, .command]), "Super's modifiers are held")
        XCTAssertFalse(five.flags.contains(.shift) || five.flags.contains(.option), "Hyper's are not: it was let go before")
        XCTAssertEqual(rig.world.down, [5, 59, 55], "exactly Super's modifiers are down now")
        rig.give(.up(5, at: 1.2))
        rig.give(.up(superKey, at: 1.25))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertEqual(rig.arbiter.heldModifierFlags, [])
    }

    /// A made-up hold: its key and then another key put a plain key (200) down for as long as its key is held.
    private struct HoldsKey200: KeyRecognizer {
        var id: String { "test-holds-200" }
        var maxWait: TimeInterval { 0.2 }
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == 100, first.isDown == true else { return .no }
            guard let next = window.dropFirst().first(where: { $0.isDown == true }) else { return .maybe }
            return .matched(KeyMatch(consumed: 1, output: [.down(200, at: next.time)], release: [.up(200, at: next.time)]))
        }
    }

    func testTheLastFlagsHaveNoModifierThatWasLetGo() {
        var rig = Rig([K.hyper(tap: .nothing), HoldsKey200()])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.down(100, at: 1.05))
        rig.give(.down(5, at: 1.1))                  // 100 holds key 200
        rig.give(.up(hyper, at: 1.2))                // Hyper is let go: its modifiers with it
        XCTAssertEqual(rig.arbiter.heldCodes, [200])
        let posts = rig.arbiter.endAll()
        XCTAssertEqual(tokens(posts), ["200u"])
        XCTAssertEqual(posts.first?.flags.intersection(allFour), [], "Hyper's modifiers were let go before: no flag of them is left on it")
    }

    // MARK: - 3. The recognizer reads the flags of the moment, not of its first key

    func testAShiftLetGoBeforeTheNextKeyIsPutDownByHyperAndCarried() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 0.9))
        rig.give(.down(hyper, at: 1.0, flags: leftShift))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.05))
        rig.give(.down(4, at: 1.1))
        XCTAssertEqual(tokens(rig.sent.filter { $0.time >= 1.1 }), ["59d", "58d", "56d", "55d", "4d"], "Shift is not the user's any more: Hyper puts it down")
        XCTAssertTrue(rig.first(4, .down)!.flags.contains(allFour), "and the key carries it")
        XCTAssertTrue(rig.arbiter.heldModifierFlags.contains(.shift))
        // The user's Shift up came first, in its time; what Dexterity put down after it stays down.
        XCTAssertEqual(rig.world.down, [4, 55, 56, 58, 59])
        XCTAssertLessThan(rig.sent.firstIndex { $0.code == 56 && $0.isDown == false }!, rig.sent.firstIndex { $0.code == 59 && $0.isDown == true }!)
        rig.give(.up(4, at: 1.2))
        rig.give(.up(hyper, at: 1.3))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertEqual(rig.sent.filter { $0.code == 56 && $0.isDown == false }.count, 2, "the user's, and Hyper's own: no more")
    }

    func testAHoldThatTimesOutReadsTheFlagsAtItsTime() {
        var rig = Rig([K.hyper(tap: .nothing, holdTime: 0.3)])
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 0.9))
        rig.give(.down(hyper, at: 1.0, flags: leftShift))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.1))
        rig.receive(rig.arbiter.timeUp(now: 1.3))
        XCTAssertTrue(rig.sent.contains { $0.code == 56 && $0.time == 1.3 && $0.isDown == true }, "Shift was let go at 1.1: Hyper puts it down")
        XCTAssertTrue(rig.arbiter.heldModifierFlags.contains(.shift))
        XCTAssertEqual(rig.world.down, [55, 56, 58, 59], "the Shift let go at 1.1 came first, Hyper's down after it")
    }

    func testAnEscapeTapAfterShiftWasLetGoHasNoShift() {
        var rig = Rig([K.hyper(tap: .key(KeyCombo(key: "escape", modifiers: [])))])
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 0.9))
        rig.give(.down(hyper, at: 1.0, flags: leftShift))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.05))
        rig.give(.up(hyper, at: 1.1))
        let escape = rig.first(53, .down)
        XCTAssertNotNil(escape)
        XCTAssertEqual(escape?.flags.intersection(allFour), [], "the Shift was let go before the tap's up")
        XCTAssertEqual(rig.world.down, [])
    }

    func testHyperAndSuperRolledTogetherPutNoModifierDownTwice() {
        var rig = Rig([K.hyper(tap: .nothing), K.superKey(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(superKey, at: 1.02))
        rig.give(.down(4, at: 1.04))
        let downs = rig.sent.filter { $0.kind == .flagsChanged && $0.isDown == true }.map(\.code)
        XCTAssertEqual(downs.sorted(), [55, 56, 58, 59], "each modifier went down once")
        XCTAssertEqual(Set(downs).count, downs.count)
        XCTAssertTrue(rig.first(4, .down)!.flags.contains(allFour))
        // Let go in the other order: the one let go first leaves what the other holds.
        rig.give(.up(4, at: 1.1))
        rig.give(.up(hyper, at: 1.15))
        XCTAssertEqual(tokens(rig.sent.filter { $0.kind == .flagsChanged && $0.isDown == false }), ["56u", "58u"])
        rig.give(.up(superKey, at: 1.2))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testAShiftTheUserHoldsAcrossHyperIsNeverPutDownOrLetGoByIt() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 1.05))   // the user's Shift, while Hyper waits
        rig.give(.down(4, at: 1.1, flags: leftShift))
        XCTAssertEqual(rig.sent.filter { $0.kind == .flagsChanged && $0.code == 56 && $0.isDown == true }.count, 1, "only the user's own down")
        rig.give(.up(4, at: 1.15, flags: leftShift))
        rig.give(.up(hyper, at: 1.2, flags: leftShift))
        XCTAssertFalse(rig.sent.contains { $0.code == 56 && $0.isDown == false }, "Hyper did not let go of the user's Shift")
        XCTAssertEqual(rig.world.down, [56], "his Shift is still down")
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.3))
        XCTAssertEqual(rig.world.down, [])
    }

    func testAShiftPressedWhileHyperIsHeldAndStillHeldWhenItIsLetGoStaysDown() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 1.1))
        rig.give(.up(hyper, at: 1.2, flags: leftShift))
        XCTAssertEqual(tokens(rig.sent.filter { $0.kind == .flagsChanged && $0.isDown == false }), ["55u", "58u", "59u"], "not the user's Shift")
        XCTAssertEqual(rig.world.down, [4, 56])
    }

    func testEndingAllLetsGoOfEverythingDexterityPutDownEvenWhatTheUserSeemsToHold() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 1.1))
        let posts = rig.arbiter.endAll(flags: leftShift)
        XCTAssertEqual(tokens(posts), ["55u", "56u", "58u", "59u"], "an end may follow a blind interval: nothing is kept down")
    }

    func testAnEndLetsGoOfTwoHoldersWithoutTheModifiersTheFirstOneLetGo() {
        // Hyper and Super both hold, another recognizer's key waits, both are let go behind it, then an end with the live flags.
        var rig = Rig([K.hyper(tap: .nothing), K.superKey(tap: .nothing), K.TapOrHold()])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.up(4, at: 1.03))
        rig.give(.down(superKey, at: 1.05))
        rig.give(.down(5, at: 1.07))
        rig.give(.up(5, at: 1.08))
        rig.give(.down(K.tapKey, at: 1.1))           // waits
        rig.give(.up(hyper, at: 1.12))               // queued behind it
        rig.give(.up(superKey, at: 1.14))            // queued behind it
        let posts = rig.arbiter.endAll(flags: allFour)
        rig.receive(posts)
        XCTAssertEqual(rig.world.down, [], "nothing is left down")
        XCTAssertEqual(posts.last.map { $0.flags.intersection(allFour) }, [], "the last up shows none of the modifiers let go before it")
    }

    // MARK: - Round 3

    func testEveryEndLetsGoWhenTheSystemShowsWhatDexterityPostedToo() {
        // The live system state has the modifiers Dexterity itself posted: they are no proof that the user holds them.
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.receive(rig.arbiter.endAll(flags: allFour))
        XCTAssertEqual(rig.world.down, [4], "all four were let go; only the typed key is down (it is the user's)")
        var plain = Rig([K.hyper(tap: .nothing)])
        plain.give(.down(hyper, at: 1.0))
        plain.give(.down(4, at: 1.02))
        plain.give(.up(4, at: 1.1, flags: allFour))
        plain.give(.up(hyper, at: 1.2, flags: allFour))
        XCTAssertEqual(plain.world.down, [], "a plain up of Hyper's key lets go though the events' flags show them")
    }

    func testAModifierTheUserHoldsIsNeverLetGoByHyperButOnlyFromWhatTheyReallyDid() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift.union(allFour), time: 1.1))   // the user's own Shift
        rig.give(.up(hyper, at: 1.2, flags: leftShift.union(allFour)))
        XCTAssertFalse(rig.sent.contains { $0.code == 56 && $0.isDown == false }, "his Shift stays")
        rig.receive(rig.arbiter.endAll(flags: allFour))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.4))
        XCTAssertEqual(rig.world.down, [4])
    }

    /// ADR-0050 point 7: nothing is counted. A second press closes the old hold, so the first of the two ups lets go.
    func testASecondKeyboardPressingTheHoldersKeyOrphansNothing() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.down(hyper, at: 1.1))              // the other keyboard
        rig.give(.down(5, at: 1.12))
        XCTAssertTrue(rig.world.down.isSuperset(of: [55, 56, 58, 59]), "the new press holds")
        rig.give(.up(hyper, at: 1.2))                // first keyboard
        XCTAssertEqual(rig.world.down, [4, 5], "the first up lets go of the modifiers")
        rig.give(.up(hyper, at: 1.3))                // second keyboard: an orphan up
        rig.give(.up(4, at: 1.31))
        rig.give(.up(5, at: 1.32))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertEqual(rig.arbiter.heldModifierFlags, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testASecondKeyboardTappingTheHoldersKeyAsItselfOrphansNothing() {
        var rig = Rig([K.hyper(tap: .itself)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.down(hyper, at: 1.1))
        rig.give(.up(hyper, at: 1.15))               // a tap on the other keyboard
        rig.give(.up(hyper, at: 1.3))
        rig.give(.up(4, at: 1.31))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    /// #127: the up of a holder never came (a Bluetooth keyboard went away). The next press puts everything right, and lets go
    /// without the tap action: no Escape for a press that nobody ended.
    func testALostUpHealsAtTheNextPressWithoutTheTapAction() {
        for tap in [HeldModifiersRecognizer.Tap.nothing, .itself] {
            var rig = Rig([K.hyper(tap: tap)])
            rig.give(.down(hyper, at: 1.0))
            rig.give(.down(4, at: 1.02))
            rig.give(.up(4, at: 1.05))
            // The up of Hyper is lost.
            rig.give(.down(hyper, at: 9.0))
            XCTAssertEqual(rig.world.down, [], "\(tap): the old hold is let go at once, and nothing is tapped")
            rig.give(.down(5, at: 9.02))
            XCTAssertTrue(rig.world.down.isSuperset(of: [55, 56, 58, 59]), "\(tap): the new press is Hyper as ever")
            rig.give(.up(5, at: 9.05))
            rig.give(.up(hyper, at: 9.1))
            XCTAssertEqual(rig.world.down, [], "\(tap)")
            XCTAssertEqual(rig.arbiter.heldModifierFlags, [])
            XCTAssertTrue(rig.arbiter.isIdle)
        }
    }

    /// The same for a press whose new one is only tapped, and for an end (Pause, Quit) after a lost up.
    func testALostUpThenATapOrAnEndLeavesNothingDown() {
        var tapped = Rig([K.hyper(tap: .nothing)])
        tapped.give(.down(hyper, at: 1.0))
        tapped.give(.down(4, at: 1.02))
        tapped.give(.up(4, at: 1.05))
        tapped.give(.down(hyper, at: 9.0))
        tapped.give(.up(hyper, at: 9.05))
        XCTAssertEqual(tapped.world.down, [])
        XCTAssertTrue(tapped.arbiter.isIdle)

        var ended = Rig([K.hyper(tap: .nothing)])
        ended.give(.down(hyper, at: 1.0))
        ended.give(.down(4, at: 1.02))
        ended.give(.up(4, at: 1.05))
        ended.give(.down(hyper, at: 9.0))
        ended.receive(ended.arbiter.endAll())
        XCTAssertEqual(ended.world.down, [])
        XCTAssertTrue(ended.arbiter.isIdle)
    }

    func testASecondPressWhileTheFirstStillWaitsOrphansNothing() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(hyper, at: 1.02))             // the other keyboard, before any key
        rig.give(.down(4, at: 1.05))
        rig.give(.up(hyper, at: 1.1))
        rig.give(.up(hyper, at: 1.2))
        rig.give(.up(4, at: 1.21))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testASuperTapAfterHyperWasLetGoBehindItGoesOutWithWhatIsDownThen() {
        var rig = Rig([K.hyper(tap: .nothing),
                       HeldModifiersRecognizer(code: superKey, modifiers: [.ctrl, .cmd], tap: .key(KeyCombo(key: "space", modifiers: [.opt])))])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(superKey, at: 1.02))          // Hyper takes hold, Super waits
        rig.give(.up(hyper, at: 1.05))               // queued behind it
        rig.give(.up(superKey, at: 1.08))            // the tap
        let space = rig.first(49, .down)
        XCTAssertNotNil(space)
        XCTAssertEqual(space?.flags.intersection(allFour), [.option], "Hyper's modifiers were let go before it; its own Option is down")
        let order = rig.sent.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }
        XCTAssertEqual(order.suffix(4), ["58d", "49d", "49u", "58u"], "Option goes down around the key, after Hyper's ups")
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testAUserModifierThatDecidesHyperGoesOnFirstWithItsOwnFlags() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 1.05))
        XCTAssertEqual(tokens(rig.sent), ["56d", "59d", "58d", "55d"], "the user's Shift first, Hyper's others after it")
        XCTAssertEqual(rig.sent[0].flags, leftShift)
        XCTAssertTrue(rig.sent[1].flags.contains(.shift), "the Shift is down when they go down")
        XCTAssertEqual(rig.world.kindViolations, [])
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.2))
        rig.give(.up(hyper, at: 1.3))
        XCTAssertEqual(rig.world.down, [])
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testThePickerOffersAValidKeyFromTheFileThatIsNotInTheList() {
        XCTAssertFalse(SuperSettings.tapKeys.contains("minus"))
        XCTAssertNotNil(KeyCodes.byName["minus"])
        XCTAssertTrue(SuperSettings.tapKeyChoices(including: "minus").contains("minus"))
        XCTAssertEqual(SuperSettings.tapKeyChoices(including: "space"), SuperSettings.tapKeys, "a listed key adds nothing")
        XCTAssertEqual(SuperSettings.tapKeyChoices(including: "no-such-key"), SuperSettings.tapKeys, "an invalid one is not offered")
    }

    func testTheUkrainianProblemTextsUseTheStandardWordForRemaps() {
        for role in [HyperSuperRole.hyper, .super] {
            let text = Loc.$override.withValue("uk") { HyperSuperProblem(role: role, reason: .keyRemapped).message }
            XCTAssertTrue(text.contains("перепризначень"), text)
            XCTAssertFalse(text.contains("переназначень"), text)
        }
    }

    // MARK: - Round 4

    private func control(_ code: UInt16, down: Bool, others: KeyFlags = [], at time: TimeInterval) -> KeyEvent {
        KeyEvent(code: code, kind: .flagsChanged, flags: down ? (KeyFlags.flags(forModifierCode: code) ?? []).union(others) : others, time: time)
    }

    func testControlAndCommandLetGoWhileBlindDoNotPoisonALaterHyper() {
        // Ctrl+Cmd+Q locks the screen: the ups are never seen. The arbiter is idle, no end runs.
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(control(59, down: true, at: 0.9))
        rig.give(control(55, down: true, others: [.control, KeyFlags(rawValue: 0x1)], at: 0.95))
        rig.world.receive([control(55, down: false, at: 1.0), control(59, down: false, at: 1.01)])   // the system saw them, the tap did not
        rig.give(.down(hyper, at: 5.0))
        rig.give(.down(4, at: 5.02))
        rig.give(.up(4, at: 5.1))
        rig.give(.up(hyper, at: 5.2))
        XCTAssertEqual(rig.world.down, [], "Control and Command Hyper put down are let go")
        XCTAssertTrue(rig.arbiter.isIdle)
    }

    func testACommandLetGoWhileBlindDoesNotPoisonALaterHyper() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(control(55, down: true, at: 0.9))
        rig.world.receive([control(55, down: false, at: 1.0)])
        rig.give(.down(hyper, at: 5.0))
        rig.give(.down(4, at: 5.02))
        rig.give(.up(hyper, at: 5.2, flags: []))
        rig.give(.up(4, at: 5.21))
        XCTAssertEqual(rig.world.down, [])
    }
}
