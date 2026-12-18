import XCTest
@testable import DexterityCore

/// Trigger recording (#5): what the trackpad arms, the arbiter staying silent across a reconfiguration
/// mid-gesture, and the slot that decides who finishes a recording.
final class TriggerRecordingTests: XCTestCase {
    private let settings = GestureSettings()
    private let recordable = TriggerRecording.recordableTrackpadTriggers

    private func fingers(_ count: Int, x: Double, y: Double, gap: Double = 0.05) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0, x: x + Double($0) * gap, y: y) }
    }

    private func arbiter(_ triggers: Set<Trigger>) -> GestureArbiter {
        let arbiter = GestureArbiter(settings: settings)
        arbiter.configure(activeTriggers: triggers, settings: settings)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [(Double, [TouchPoint])]) -> [Trigger] {
        frames.flatMap { arbiter.process(TouchFrame(timestamp: $0.0, touches: $0.1)) }
    }

    /// Three fingers moving up from y = 0.2 by `step`, `count` frames, starting at time `t`.
    private func swipeUp(from t: Double, y: Double = 0.2, count: Int, step: Double = 0.03) -> [(Double, [TouchPoint])] {
        (0..<count).map { (t + Double($0) * 0.02, fingers(3, x: 0.4, y: y + Double($0) * step)) }
    }

    // MARK: - The recordable set

    func testRecordableSetIsExactlyWhatARuleCanUseExceptClicksAndScrolls() {
        var expected = Set<Trigger>()
        for n in 2...5 {
            expected.insert(.trackpadTap(fingers: n))
            expected.insert(.trackpadPinch(fingers: n, direction: .inward))
            expected.insert(.trackpadPinch(fingers: n, direction: .outward))
        }
        for n in 3...5 {
            for direction in SwipeDirection.allCases {
                expected.insert(.trackpadSwipe(fingers: n, direction: direction))
            }
            // Diagonals (#58).
            for direction in SwipeDirection.diagonals {
                expected.insert(.trackpadSwipe(fingers: n, direction: direction))
            }
        }
        // Edge slides (#65): a fresh touch on an edge that slides along it is deliberate, not a click.
        expected.insert(.trackpadEdgeSlide(edge: .left))
        expected.insert(.trackpadEdgeSlide(edge: .right))
        // Two fingers swiping in from an edge (#58): also a fresh touch on a strip, not a scroll elsewhere.
        for edge in SwipeEdge.allCases {
            expected.insert(.trackpadEdgeSwipe(edge: edge))
        }
        // Rotations with 2-5 fingers, both ways (#59): fingers turning in place, which no scroll or click is.
        for n in 2...5 {
            for direction in RotateDirection.allCases {
                expected.insert(.trackpadRotate(fingers: n, direction: direction))
            }
        }
        // Taps beside 1-3 resting fingers, either side (#57): fingers rest first, then another taps beside them.
        for resting in 1...3 {
            for side in TipTapSide.allCases {
                expected.insert(.trackpadTipTap(resting: resting, side: side))
            }
        }
        XCTAssertEqual(recordable, expected)
        XCTAssertEqual(recordable.count, 4 + 8 + 12 + 2 + 12 + 4 + 8 + 6)
        XCTAssertFalse(recordable.contains(.trackpadTap(fingers: 1)), "a click")
        for direction in SwipeDirection.allCases {
            XCTAssertFalse(recordable.contains(.trackpadSwipe(fingers: 2, direction: direction)), "a scroll")
        }
        XCTAssertTrue(recordable.allSatisfy { $0.sourceModuleID == "trackpad" })
    }

    func testRecordableArbiterRecognizesEveryKind() {
        let tap = arbiter(recordable)
        // Since #55 a 2-finger tap needs what a live frame carries: each finger's phase, the button state.
        let live = fingers(2, x: 0.4, y: 0.5).map { TouchPoint(id: $0.id, x: $0.x, y: $0.y, phase: .touching) }
        XCTAssertEqual([TouchFrame(timestamp: 0, touches: live, pressed: false),
                        TouchFrame(timestamp: 0.05, touches: live, pressed: false),
                        TouchFrame(timestamp: 0.1, touches: [])].flatMap { tap.process($0) },
                       [.trackpadTap(fingers: 2)])

        let swipe = arbiter(recordable)
        XCTAssertEqual(run(swipe, [(0, fingers(5, x: 0.2, y: 0.5)), (0.1, fingers(5, x: 0.45, y: 0.5)), (0.15, [])]),
                       [.trackpadSwipe(fingers: 5, direction: .right)])

        let pinch = arbiter(recordable)
        let wide = [TouchPoint(id: 0, x: 0.35, y: 0.5), TouchPoint(id: 1, x: 0.65, y: 0.5)]
        let narrow = [TouchPoint(id: 0, x: 0.45, y: 0.5), TouchPoint(id: 1, x: 0.55, y: 0.5)]
        XCTAssertEqual(run(pinch, [(0, narrow), (0.3, wide), (0.35, [])]), [.trackpadPinch(fingers: 2, direction: .outward)])

        let scroll = arbiter(recordable)
        XCTAssertEqual(run(scroll, [(0, fingers(2, x: 0.4, y: 0.2)), (0.1, fingers(2, x: 0.4, y: 0.6)), (0.15, [])]), [],
                       "a two-finger scroll is not recorded")
    }

    // MARK: - Reconfiguring mid-gesture (GestureArbiter rule 4)

    func testRecordingStartedMidGestureRecordsNothingUntilTheLift() {
        let a = arbiter([.trackpadSwipe(fingers: 3, direction: .up)])
        // Fingers down and moving, not yet far enough for the rule.
        XCTAssertEqual(run(a, swipeUp(from: 0, count: 3)), [])
        a.configure(activeTriggers: recordable, settings: settings)
        // The same movement goes on well past the threshold: neither recorded nor fired.
        XCTAssertEqual(run(a, swipeUp(from: 0.06, y: 0.26, count: 10)), [])
        XCTAssertEqual(run(a, [(0.3, [])]), [], "nothing on the lift either")
        // The next gesture is recorded.
        XCTAssertEqual(run(a, swipeUp(from: 0.5, count: 6)), [.trackpadSwipe(fingers: 3, direction: .up)])
    }

    func testRecordingEndedMidGestureFiresNoRuleUntilTheLift() {
        let a = arbiter(recordable)
        let rule = Trigger.trackpadSwipe(fingers: 3, direction: .up)
        // Recognized while the fingers are still moving.
        XCTAssertEqual(run(a, swipeUp(from: 0, count: 6)), [rule])
        // Recording ends; the normal recognizers come back while the fingers are still down.
        a.configure(activeTriggers: [rule], settings: settings)
        // The rest of the same movement would be a fresh swipe for the new recognizers.
        XCTAssertEqual(run(a, swipeUp(from: 0.12, y: 0.38, count: 10)), [], "the rule must not fire")
        XCTAssertEqual(run(a, [(0.4, [])]), [])
        // After the lift the rule works again.
        XCTAssertEqual(run(a, swipeUp(from: 0.6, count: 6)), [rule])
    }

    func testReconfigureWithoutFingersDownTakesEffectAtOnce() {
        let a = arbiter([])
        XCTAssertEqual(run(a, [(0, fingers(3, x: 0.4, y: 0.5)), (0.05, [])]), [])
        a.configure(activeTriggers: recordable, settings: settings)
        XCTAssertEqual(run(a, [(0.2, fingers(4, x: 0.4, y: 0.5)), (0.25, [])]), [.trackpadTap(fingers: 4)])
    }

    func testResetForgetsALostLift() {
        let a = arbiter(recordable)
        XCTAssertEqual(run(a, [(0, fingers(3, x: 0.4, y: 0.5))]), [])
        a.configure(activeTriggers: recordable, settings: settings) // fingers down: wait for the lift
        a.reset() // the stream restarted; that lift will never come
        XCTAssertEqual(run(a, [(1, fingers(4, x: 0.4, y: 0.5)), (1.05, [])]), [.trackpadTap(fingers: 4)])
    }

    // MARK: - The slot

    func testSlotTransitions() {
        let slot = TriggerRecordingSlot()
        XCTAssertEqual(slot.state, .idle)
        XCTAssertNil(slot.claim(outcome: .cancelled), "nothing to claim")
        XCTAssertNil(slot.takeOutcome())

        let first = slot.begin()
        XCTAssertEqual(slot.state, .recording(first))
        XCTAssertNil(slot.claim(first + 1, outcome: .timedOut), "a stale timeout claims nothing")
        XCTAssertEqual(slot.claim(first, outcome: .timedOut), first)
        XCTAssertEqual(slot.state, .closing(first))
        XCTAssertNil(slot.claim(outcome: .cancelled), "claimed once only")
        XCTAssertEqual(slot.takeOutcome()?.outcome, .timedOut)
        XCTAssertNil(slot.takeOutcome(), "the outcome is handed out once")
        slot.close(first)
        XCTAssertEqual(slot.state, .idle)

        let second = slot.begin()
        XCTAssertEqual(slot.claim(outcome: .cancelled), second)
        let third = slot.begin()
        slot.close(second) // late close of the old recording
        XCTAssertEqual(slot.state, .recording(third), "does not end the new recording")
        XCTAssertNil(slot.claim(first, outcome: .timedOut), "an old timeout does not end it either")
    }

    func testExactlyOneClaimWinsAndItsOutcomeIsTakenOnce() {
        let slot = TriggerRecordingSlot()
        for _ in 0..<200 {
            let id = slot.begin()
            let wins = Counter(0)
            let taken = Counter(0)
            DispatchQueue.concurrentPerform(iterations: 8) { i in
                // Input thread (any recording), timeout (this id), cancel (any); then each reports.
                if slot.claim(i % 2 == 0 ? nil : id, outcome: i % 2 == 0 ? .cancelled : .timedOut) != nil {
                    wins.increment()
                }
                if let pending = slot.takeOutcome() {
                    XCTAssertEqual(pending.id, id)
                    taken.increment()
                }
            }
            XCTAssertEqual(wins.value, 1)
            XCTAssertEqual(taken.value, 1)
            slot.close(id)
        }
    }

    // MARK: - Formats

    func testCommandsAndOutcomesRoundTripAsJSON() throws {
        for command in [Command.startTriggerRecording, .cancelTriggerRecording] {
            XCTAssertEqual(try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(command)), command)
        }
        let outcomes: [TriggerRecordingOutcome] = [
            .recorded(.trackpadSwipe(fingers: 4, direction: .left)),
            .recorded(.keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd, .opt]))),
            .cancelled,
            .timedOut
        ]
        for outcome in outcomes {
            XCTAssertEqual(try JSONDecoder().decode(TriggerRecordingOutcome.self, from: JSONEncoder().encode(outcome)), outcome)
        }
    }
}

/// A counter for the contention test.
private final class Counter<Value: BinaryInteger>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) { storage = value }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}
