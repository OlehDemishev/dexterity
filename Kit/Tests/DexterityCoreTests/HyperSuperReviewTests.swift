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
        XCTAssertEqual(tokens(rig.sent), ["59d", "58d", "56d", "55d", "105d"], "Hyper took hold, then F13 went on; no F18 reached the app")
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

    func testSuperKeepsItsModifiersWhenHyperIsLetGoFirst() {
        var rig = Rig([K.hyper(tap: .nothing), K.superKey(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(.up(4, at: 1.03))
        rig.give(.down(superKey, at: 1.1))           // waits
        rig.give(.up(hyper, at: 1.12))               // queued behind it
        rig.give(.down(5, at: 1.15))                 // Super takes hold, Hyper is let go
        let five = rig.sent.last { $0.code == 5 && $0.kind == .down }!
        XCTAssertTrue(five.flags.contains([.control, .command]), "Super's modifiers are still held")
        XCTAssertFalse(five.flags.contains(.shift) || five.flags.contains(.option), "Hyper's are not")
        XCTAssertEqual(tokens(rig.sent.filter { $0.kind == .flagsChanged && $0.isDown == false }), ["56u", "58u"], "only the ones nobody holds go up")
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
    }

    func testAHoldThatTimesOutReadsTheFlagsAtItsTime() {
        var rig = Rig([K.hyper(tap: .nothing, holdTime: 0.3)])
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 0.9))
        rig.give(.down(hyper, at: 1.0, flags: leftShift))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 1.1))
        rig.receive(rig.arbiter.timeUp(now: 1.3))
        XCTAssertTrue(rig.sent.contains { $0.code == 56 && $0.time == 1.3 && $0.isDown == true }, "Shift was let go at 1.1: Hyper puts it down")
        XCTAssertTrue(rig.arbiter.heldModifierFlags.contains(.shift))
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

    func testEndingAllDoesNotLetGoOfAShiftTheUserHolds() {
        var rig = Rig([K.hyper(tap: .nothing)])
        rig.give(.down(hyper, at: 1.0))
        rig.give(.down(4, at: 1.02))
        rig.give(KeyEvent(code: 56, kind: .flagsChanged, flags: leftShift, time: 1.1))
        let posts = rig.arbiter.endAll(flags: leftShift)
        XCTAssertEqual(tokens(posts), ["55u", "58u", "59u"])
    }
}
