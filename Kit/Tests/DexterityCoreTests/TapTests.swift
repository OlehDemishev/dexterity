import XCTest
@testable import DexterityCore

/// 1- and 2-finger taps and double taps (#55, ADR-0039): synthetic frames 10 ms apart, as the trackpad module
/// hands them over (each finger's phase, the button state), unless a test says otherwise.
final class SmallTapTests: XCTestCase {
    private let settings = GestureSettings()
    /// A Magic Trackpad's surface, as #53 reports it: millimetres apply.
    private let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)
    private let tap1 = Trigger.trackpadTap(fingers: 1)
    private let tap2 = Trigger.trackpadTap(fingers: 2)

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil, settings: GestureSettings? = nil) -> GestureArbiter {
        let s = settings ?? self.settings
        let a = GestureArbiter(settings: s, device: device)
        a.configure(activeTriggers: triggers, settings: s)
        return a
    }

    /// Live fingers at these points: id 1, 2, … touching.
    private func live(_ points: [(Double, Double)], phase: TouchPhase? = .touching, size: Double? = 0.8) -> [TouchPoint] {
        points.enumerated().map { TouchPoint(id: $0.offset + 1, x: $0.element.0, y: $0.element.1, size: size, phase: phase) }
    }

    /// A still touch of `points` lasting `frames` × 10 ms, then the lift, from `t`.
    private func still(_ points: [(Double, Double)], frames: Int = 8, from t: Double = 0, pressed: Bool? = false,
                       phase: TouchPhase? = .touching, size: Double? = 0.8) -> [TouchFrame] {
        (0..<frames).map { TouchFrame(timestamp: t + Double($0) * 0.01, touches: live(points, phase: phase, size: size), pressed: pressed) }
            + [TouchFrame(timestamp: t + Double(frames) * 0.01, touches: [])]
    }

    private func run(_ a: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        frames.flatMap { a.process($0) }
    }

    private func events(_ a: GestureArbiter, _ frames: [TouchFrame]) -> [GestureEvent] {
        frames.flatMap { a.processEvents($0) }
    }

    private func misses(_ a: GestureArbiter) -> [GestureMiss] {
        a.recognizers.compactMap(\.miss)
    }

    // MARK: - What fires

    func testAStillShortTouchIsAOneFingerTap() {
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.5)])), [tap1])
        XCTAssertEqual(run(arbiter([tap2]), still([(0.4, 0.5), (0.5, 0.5)])), [tap2])
    }

    func testNothingFiresWithoutARule() {
        // ADR-0005: no rule for a one-finger tap, no recognizer, nothing changes for anyone.
        let a = arbiter([.trackpadTap(fingers: 3)])
        XCTAssertEqual(run(a, still([(0.5, 0.5)])), [])
        XCTAssertFalse(a.recognizers.contains { ($0 as? TapRecognizer)?.fingers == 1 })
    }

    // MARK: - Pointing, scrolling, resting

    func testPointingIsNoTapOnBothSidesOfTheLimit() {
        let limit = settings.taps.smallTapMaxMovementMM / trackpad.width!  // along x
        for (moved, fires) in [(limit * 0.9, true), (limit * 1.1, false)] {
            let a = arbiter([tap1], device: trackpad)
            let frames = (0..<8).map { i in
                TouchFrame(timestamp: Double(i) * 0.01, touches: live([(0.5 + moved * Double(i) / 7, 0.5)]), pressed: false)
            } + [TouchFrame(timestamp: 0.08, touches: [])]
            XCTAssertEqual(run(a, frames), fires ? [tap1] : [], "moved \(moved * trackpad.width!) mm")
            if !fires {
                XCTAssertTrue(misses(a).contains(.tapFingerMoved(limit: settings.taps.smallTapMaxMovementMM, inMillimetres: true)))
            }
        }
    }

    func testPointingWithoutTheDeviceSizeUsesTheFallback() {
        let limit = settings.taps.smallTapMaxMovementFallback
        for (moved, fires) in [(limit * 0.9, true), (limit * 1.1, false)] {
            let frames = [TouchFrame(timestamp: 0, touches: live([(0.5, 0.5)]), pressed: false),
                          TouchFrame(timestamp: 0.05, touches: live([(0.5, 0.5 + moved)]), pressed: false),
                          TouchFrame(timestamp: 0.1, touches: [])]
            XCTAssertEqual(run(arbiter([tap1]), frames), fires ? [tap1] : [])
        }
    }

    func testTwoFingerScrollingIsNoTap() {
        let a = arbiter([tap2], device: trackpad)
        let frames = (0..<15).map { i in
            TouchFrame(timestamp: Double(i) * 0.01, touches: live([(0.4, 0.5 + Double(i) * 0.01), (0.5, 0.5 + Double(i) * 0.01)]), pressed: false)
        } + [TouchFrame(timestamp: 0.15, touches: [])]
        XCTAssertEqual(run(a, frames), [])
    }

    func testAPinchOfTwoFingersWhoseCentreStaysIsNoTap() {
        // The centre does not move, each finger does: only the per-finger check sees it.
        let a = arbiter([tap2], device: trackpad)
        let frames = (0..<10).map { i in
            TouchFrame(timestamp: Double(i) * 0.01, touches: live([(0.4 - Double(i) * 0.003, 0.5), (0.6 + Double(i) * 0.003, 0.5)]), pressed: false)
        } + [TouchFrame(timestamp: 0.1, touches: [])]
        XCTAssertEqual(run(a, frames), [])
    }

    func testARestingFingerIsNoTap() {
        let limit = settings.tapMaxDuration
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.5)], frames: Int(limit * 100) - 2)), [tap1], "just under the limit")
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.5)], frames: Int(limit * 100) + 5)), [], "over the limit")
    }

    func testAThumbRestingWhileAFingerTapsIsNoOneFingerTap() {
        let a = arbiter([tap1, tap2])
        let thumb = (0.3, 0.1)
        var frames = (0..<40).map { TouchFrame(timestamp: Double($0) * 0.01, touches: live([thumb]), pressed: false) }
        frames += (40..<48).map { TouchFrame(timestamp: Double($0) * 0.01, touches: live([thumb, (0.6, 0.6)]), pressed: false) }
        frames += [TouchFrame(timestamp: 0.48, touches: live([thumb]), pressed: false), TouchFrame(timestamp: 0.6, touches: [])]
        XCTAssertEqual(run(a, frames), [], "2 fingers at most, and the thumb was down far too long for a 2-finger tap")
    }

    // MARK: - Clicks, palms, hovering, old recordings

    func testAPhysicalClickIsNoTap() {
        let a = arbiter([tap1, tap2])
        var frames = still([(0.5, 0.5)])
        frames[3].pressed = true
        XCTAssertEqual(run(a, frames), [])
        XCTAssertTrue(misses(a).contains(.tapClicked))
        var two = still([(0.4, 0.5), (0.5, 0.5)])
        two[4].pressed = true  // macOS makes a two-finger click a secondary click: the right button
        XCTAssertEqual(run(arbiter([tap2]), two), [])
    }

    func testTheClickOfTapToClickAtTheLiftIsNoClick() {
        // macOS clicks for tap to click as the finger lets go: the button is down only in a frame that no longer presses.
        var frames = still([(0.5, 0.5)])
        frames[7] = TouchFrame(timestamp: 0.07, touches: live([(0.5, 0.5)], phase: .breaking), pressed: true)
        XCTAssertEqual(run(arbiter([tap1]), frames), [tap1])
    }

    /// Review of #55, blocker 2: a brisk two-finger click where the other finger is still landing, only
    /// hovering, or already letting go on the frames where the button is down.
    func testAClickWithAnyFingerPressingIsNoTap() {
        for other in [TouchPhase.starting, .hovering, .breaking] {
            let a = arbiter([tap2])
            let frames = [
                TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.4, y: 0.5, phase: .making),
                                                   TouchPoint(id: 2, x: 0.5, y: 0.5, phase: .making)], pressed: false),
                TouchFrame(timestamp: 0.02, touches: [TouchPoint(id: 1, x: 0.4, y: 0.5, phase: .touching),
                                                      TouchPoint(id: 2, x: 0.5, y: 0.5, phase: other)], pressed: true),
                TouchFrame(timestamp: 0.04, touches: [TouchPoint(id: 1, x: 0.4, y: 0.5, phase: .touching),
                                                      TouchPoint(id: 2, x: 0.5, y: 0.5, phase: .touching)], pressed: false),
                TouchFrame(timestamp: 0.06, touches: [])
            ]
            XCTAssertEqual(run(a, frames), [], "\(other)")
            XCTAssertEqual(misses(a), [.tapClicked], "\(other)")
        }
    }

    /// Tap to click with "dragging" on holds the button down for a moment after a tap. The next touch begins
    /// with the button down; that is not its click, until the button has been up once.
    func testAButtonHeldFromBeforeTheTouchIsNotItsClick() {
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.5)], pressed: true)), [tap1], "held for the whole touch")
        var released = still([(0.5, 0.5)], pressed: true)
        for i in 3..<released.count - 1 { released[i].pressed = false }
        XCTAssertEqual(run(arbiter([tap1]), released), [tap1], "held, then let go")
        var clicked = released
        clicked[5].pressed = true
        let a = arbiter([tap1])
        XCTAssertEqual(run(a, clicked), [], "held, let go, then clicked")
        XCTAssertEqual(misses(a), [.tapClicked])
    }

    /// The trackpad's first frame after a pause can be old (arbiter rule 5): a click that comes with the
    /// touch's real start is still a click, not a button held from before.
    func testAClickAfterAStaleFirstFrameIsNoTap() {
        var frames = still([(0.5, 0.5)], pressed: true)
        frames[0].pressed = false
        for i in 1..<frames.count { frames[i].timestamp += GestureArbiter.staleFirstFrameGap + 1 }
        let a = arbiter([tap1])
        XCTAssertEqual(run(a, frames), [])
        XCTAssertEqual(misses(a), [.tapClicked])
        // Held before the stale frame too: still not this touch's click.
        frames[0].pressed = true
        XCTAssertEqual(run(arbiter([tap1]), frames), [tap1])
    }

    func testAPalmIsNoTap() {
        let maxSize = settings.taps.smallTapMaxContactSize
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.2)], size: maxSize + 0.5)), [])
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.2)], size: maxSize - 0.5)), [tap1])
    }

    func testAFingerThatOnlyHoversIsNoTap() {
        let a = arbiter([tap1])
        XCTAssertEqual(run(a, still([(0.5, 0.5)], phase: .hovering)), [])
        XCTAssertEqual(misses(a), [.tapNoContact])
        // One frame of real contact is enough.
        var frames = still([(0.5, 0.5)], phase: .hovering)
        frames[2] = TouchFrame(timestamp: 0.02, touches: live([(0.5, 0.5)], phase: .making), pressed: false)
        XCTAssertEqual(run(arbiter([tap1]), frames), [tap1])
    }

    func testWithoutPhasesOrButtonStateNothingFires() {
        // A recording made before #55, or before #53: when in doubt, nothing fires.
        let a = arbiter([tap1])
        XCTAssertEqual(run(a, still([(0.5, 0.5)], phase: nil)), [])
        XCTAssertEqual(misses(a), [.tapContactUnknown])
        XCTAssertEqual(run(arbiter([tap1]), still([(0.5, 0.5)], pressed: nil)), [])
        // 3–5 finger taps never needed either.
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 3)]), still([(0.4, 0.5), (0.5, 0.5), (0.6, 0.5)], pressed: nil, phase: nil)),
                       [.trackpadTap(fingers: 3)])
    }

    // MARK: - Larger gestures

    func testFingersOfALargerTapLandingOneByOneMakeOnlyThatTap() {
        let all: Set<Trigger> = [tap1, tap2, .trackpadTap(fingers: 3)]
        let frames = [
            TouchFrame(timestamp: 0, touches: live([(0.4, 0.5)]), pressed: false),
            TouchFrame(timestamp: 0.02, touches: live([(0.4, 0.5), (0.5, 0.5)]), pressed: false),
            TouchFrame(timestamp: 0.04, touches: live([(0.4, 0.5), (0.5, 0.5), (0.6, 0.5)]), pressed: false),
            TouchFrame(timestamp: 0.08, touches: live([(0.4, 0.5), (0.5, 0.5), (0.6, 0.5)]), pressed: false),
            TouchFrame(timestamp: 0.10, touches: live([(0.4, 0.5)]), pressed: false),
            TouchFrame(timestamp: 0.12, touches: [])
        ]
        XCTAssertEqual(run(arbiter(all), frames), [.trackpadTap(fingers: 3)])
    }

    func testAFingerThatReplacesAnotherIsNoTwoFingerTap() {
        let a = arbiter([tap2])
        let frames = [
            // Close together, so the centre hardly moves: only the third finger id tells.
            TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.48, y: 0.5, phase: .touching), TouchPoint(id: 2, x: 0.5, y: 0.5, phase: .touching)], pressed: false),
            TouchFrame(timestamp: 0.03, touches: [TouchPoint(id: 2, x: 0.5, y: 0.5, phase: .touching)], pressed: false),
            TouchFrame(timestamp: 0.05, touches: [TouchPoint(id: 2, x: 0.5, y: 0.5, phase: .touching), TouchPoint(id: 3, x: 0.48, y: 0.5, phase: .touching)], pressed: false),
            TouchFrame(timestamp: 0.08, touches: [])
        ]
        XCTAssertEqual(run(a, frames), [])
        XCTAssertEqual(misses(a), [.tooManyFingers(touched: 3)])
    }

    func testAMagicMouseHasNoOneOrTwoFingerTaps() {
        let mouse = TouchDevice(id: 3, kind: .magicMouse, width: 50, height: 90)
        let a = arbiter([tap1, tap2, .trackpadDoubleTap(fingers: 1), .trackpadTap(fingers: 3)], device: mouse)
        XCTAssertEqual(a.recognizers.compactMap { ($0 as? TapRecognizer)?.fingers }, [3])
        XCTAssertEqual(run(a, still([(0.5, 0.5)])), [])
    }

    func testAnEdgeSlideKeepsItsStrip() {
        // A finger that lands in the edge strip and slides: the slide, never a tap (ADR-0036).
        let a = arbiter([tap1, .trackpadEdgeSlide(edge: .left)], device: trackpad)
        let frames = (0..<30).map { TouchFrame(timestamp: Double($0) * 0.01, touches: live([(0.02, 0.3 + Double($0) * 0.01)]), pressed: false) }
            + [TouchFrame(timestamp: 0.3, touches: [])]
        XCTAssertEqual(events(a, frames).compactMap(\.firedTrigger), [.trackpadEdgeSlide(edge: .left)])
        // A still tap in the same strip is a tap.
        XCTAssertEqual(run(a, still([(0.02, 0.5)], from: 1)), [tap1])
    }

    func testAStaleFirstFrameStillStartsTheSessionOver() {
        // GestureArbiter rule 5 with a one-finger tap: the first frame is 900 s older than the next.
        let a = arbiter([tap1])
        let frames = [TouchFrame(timestamp: 0, touches: live([(0.5, 0.5)]), pressed: false)]
            + still([(0.5, 0.5)], from: 900)
        XCTAssertEqual(run(a, frames), [tap1])
    }

    // MARK: - Zones of small taps

    func testAOneFingerTapInACornerAndOnAnEdge() {
        let triggers: Set<Trigger> = [.trackpadTap(fingers: 1, zone: .topLeftCorner)]
        XCTAssertEqual(run(arbiter(triggers, device: trackpad), still([(0.03, 0.97)])), [.trackpadTap(fingers: 1, zone: .topLeftCorner)])
        XCTAssertEqual(run(arbiter(triggers, device: trackpad), still([(0.5, 0.97)])), [.trackpadTap(fingers: 1, zone: .topEdgeRight)])
        XCTAssertEqual(run(arbiter(triggers, device: trackpad), still([(0.5, 0.5)])), [.trackpadTap(fingers: 1, zone: .bottomRight)])
    }
}

/// Double taps (#55, GestureArbiter rule 9).
final class DoubleTapTests: XCTestCase {
    private let settings = GestureSettings()
    private let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)
    private let tap2 = Trigger.trackpadTap(fingers: 2)
    private let double2 = Trigger.trackpadDoubleTap(fingers: 2)

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil) -> GestureArbiter {
        let a = GestureArbiter(settings: settings, device: device)
        a.configure(activeTriggers: triggers, settings: settings)
        return a
    }

    private func fingers(_ count: Int, at x: Double, _ y: Double) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 0.05, y: y, phase: .touching) }
    }

    /// A tap of `count` fingers at (x, y) landing at `t`, 60 ms long; the lift comes at `t + 0.06`.
    private func tap(_ count: Int, at x: Double = 0.4, _ y: Double = 0.5, from t: Double) -> [TouchFrame] {
        [TouchFrame(timestamp: t, touches: fingers(count, at: x, y), pressed: false),
         TouchFrame(timestamp: t + 0.03, touches: fingers(count, at: x, y), pressed: false),
         TouchFrame(timestamp: t + 0.06, touches: [])]
    }

    private func events(_ a: GestureArbiter, _ frames: [TouchFrame]) -> [GestureEvent] {
        frames.flatMap { a.processEvents($0) }
    }

    /// What fired, with the waiting taps' timers run at the end, as the trackpad module's would.
    private func fired(_ a: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        var list = events(a, frames).compactMap(\.firedTrigger)
        if let token = a.waitingToken { list += a.expireWaitingTap(token: token).compactMap(\.firedTrigger) }
        return list
    }

    func testTwoQuickTapsAreADoubleTapAndNeverAlsoASingleOne() {
        let a = arbiter([tap2, double2])
        let first = events(a, tap(2, from: 0))
        guard case .waiting(let trigger, _, let after)? = first.last else { return XCTFail("\(first)") }
        XCTAssertEqual(trigger, tap2)
        XCTAssertEqual(after, settings.doubleTapInterval + GestureArbiter.waitSlack, accuracy: 1e-9)
        XCTAssertEqual(fired(a, tap(2, from: 0.2)), [double2])
        XCTAssertNil(a.waitingToken)
    }

    /// Tap to click's drag delay: the button macOS holds after the first tap is still down when the second
    /// lands, and goes up during it. The double tap still fires.
    func testADoubleTapWithTapToClickDraggingOn() {
        let a = arbiter([tap2, double2])
        let held = tap(2, from: 0.2).enumerated().map { i, frame -> TouchFrame in
            var f = frame
            if !f.touches.isEmpty { f.pressed = i == 0 }
            return f
        }
        XCTAssertEqual(fired(a, tap(2, from: 0) + held), [double2])
    }

    /// Review of #55, item 5: a stale first frame (GestureArbiter rule 5) that lands within the interval
    /// after a waiting tap must not make a touch seconds later its second tap.
    func testAStaleFirstFrameDoesNotMakeALaterTouchTheSecondTap() {
        let a = arbiter([tap2, double2])
        _ = events(a, tap(2, from: 0))
        // Its first frame carries a stale time, just after the lift; the next one is the real start, 5 s later.
        let touches = fingers(2, at: 0.4, 0.5)
        var list = a.processEvents(TouchFrame(timestamp: 0.1, touches: touches, pressed: false))
        XCTAssertEqual(list, [], "in time, by its stale clock: it may be the second tap")
        list = a.processEvents(TouchFrame(timestamp: 5, touches: touches, pressed: false))
        XCTAssertEqual(list, [.resolved(tap2)], "rule 5 starts it over: far too late, the first tap fires as it was")
        list = a.processEvents(TouchFrame(timestamp: 5.03, touches: touches, pressed: false))
            + a.processEvents(TouchFrame(timestamp: 5.06, touches: []))
        guard case .waiting(tap2, _, _)? = list.last else { return XCTFail("a first tap of its own: \(list)") }
    }

    /// A stale first frame of a real second tap that does come in time stays its second tap.
    func testAStaleFirstFrameOfASecondTapInTime() {
        let a = arbiter([tap2, double2])
        _ = events(a, tap(2, from: 10))
        let touches = fingers(2, at: 0.4, 0.5)
        var list = a.processEvents(TouchFrame(timestamp: 8, touches: touches, pressed: false))  // stale: before the lift
        list += a.processEvents(TouchFrame(timestamp: 10.2, touches: touches, pressed: false))
        list += a.processEvents(TouchFrame(timestamp: 10.25, touches: []))
        XCTAssertEqual(list, [.resolved(tap2), .waiting(tap2, token: 2, after: settings.doubleTapInterval + GestureArbiter.waitSlack)],
                       "a stale time before the lift is never in time: the first fires, the second waits on its own")
        let b = arbiter([tap2, double2])
        _ = events(b, tap(2, from: 10))
        list = b.processEvents(TouchFrame(timestamp: 10.1, touches: touches, pressed: false))
        list += b.processEvents(TouchFrame(timestamp: 11.2, touches: touches, pressed: false))  // 1.1 s later: rule 5
        XCTAssertEqual(list, [.resolved(tap2)])
    }

    /// Review of #55, item 3: whoever runs the arbiter may say no to a wait (paused, asleep, another app).
    /// The tap is then decided at once, as if no double-tap rule existed.
    func testNoWaitWhenTheEngineSaysNo() {
        let a = arbiter([tap2, double2])
        var asked: [Trigger] = []
        let list = tap(2, from: 0).flatMap { a.processEvents($0, mayWait: { asked.append($0); return false }) }
        XCTAssertEqual(list, [.fired(tap2)])
        XCTAssertEqual(asked, [double2], "asked once, with the double tap it could become")
        XCTAssertNil(a.waitingToken)
        let only = arbiter([double2])
        XCTAssertEqual(tap(2, from: 0).flatMap { only.processEvents($0, mayWait: { _ in false }) }, [],
                       "no single-tap rule: nothing fires")
    }

    /// Review of #55, item 4: with only a double-tap rule, a tap that waited and got no second tap ends as
    /// `.expired`, from the timer and from a next touch that is no second tap; a tap elsewhere fires nothing.
    func testOnlyADoubleTapRuleEndsAWaitAsExpired() {
        let zoned = Trigger.trackpadDoubleTap(fingers: 2, zone: .upper)
        let a = arbiter([zoned])
        _ = events(a, tap(2, at: 0.4, 0.8, from: 0))
        let token = try! XCTUnwrap(a.waitingToken)
        XCTAssertEqual(a.expireWaitingTap(token: token), [.expired(.trackpadTap(fingers: 2, zone: .upper))])
        _ = events(a, tap(2, at: 0.4, 0.8, from: 1))
        XCTAssertEqual(events(a, tap(3, at: 0.4, 0.8, from: 1.15)), [.expired(.trackpadTap(fingers: 2, zone: .upper))],
                       "the next touch is no second tap")
        XCTAssertEqual(events(a, tap(2, at: 0.4, 0.3, from: 2)), [], "outside the zone: no rule uses a single tap, nothing fires")
        // With a single-tap rule for the count, taps fire in every zone, as 3-5 finger taps always did.
        let b = arbiter([zoned, .trackpadTap(fingers: 2, zone: .upper)])
        XCTAssertEqual(events(b, tap(2, at: 0.4, 0.3, from: 0)), [.fired(.trackpadTap(fingers: 2, zone: .lower))])
    }

    func testTheIntervalOnBothSides() {
        let gap = settings.doubleTapInterval
        // The first lift is at 0.06; the second tap lands `gap` ± 10 ms later.
        let a = arbiter([tap2, double2])
        XCTAssertEqual(fired(a, tap(2, from: 0) + tap(2, from: 0.06 + gap - 0.01)), [double2])
        let b = arbiter([tap2, double2])
        XCTAssertEqual(fired(b, tap(2, from: 0) + tap(2, from: 0.06 + gap + 0.01)), [tap2, tap2],
                       "too late: the first fires as the second lands, the second waits and fires on its own")
    }

    func testTheDistanceOnBothSides() {
        let limit = settings.taps.doubleTapMaxDistanceMM / trackpad.width!
        let a = arbiter([tap2, double2], device: trackpad)
        XCTAssertEqual(fired(a, tap(2, at: 0.4, 0.5, from: 0) + tap(2, at: 0.4 + limit * 0.9, 0.5, from: 0.2)), [double2])
        let b = arbiter([tap2, double2], device: trackpad)
        XCTAssertEqual(fired(b, tap(2, at: 0.4, 0.5, from: 0) + tap(2, at: 0.4 + limit * 1.1, 0.5, from: 0.2)), [tap2, tap2])
    }

    func testASingleTapWaitsOnlyForItsFingerCount() {
        let a = arbiter([tap2, .trackpadTap(fingers: 3), double2])
        XCTAssertEqual(events(a, tap(3, from: 0)), [.fired(.trackpadTap(fingers: 3))], "no double-tap rule with 3 fingers: at once")
        XCTAssertNil(a.waitingToken)
    }

    func testASingleTapWaitsOnlyInTheZonesOfDoubleTapRules() {
        let a = arbiter([tap2, .trackpadDoubleTap(fingers: 2, zone: .upper)])
        XCTAssertEqual(events(a, tap(2, at: 0.4, 0.3, from: 0)), [.fired(.trackpadTap(fingers: 2, zone: .lower))], "lower: at once")
        guard case .waiting? = events(a, tap(2, at: 0.4, 0.8, from: 1)).last else { return XCTFail("upper: waits") }
        // A double-tap rule for the top edge holds a tap in the top left corner: it waits there too.
        let b = arbiter([tap2, .trackpadDoubleTap(fingers: 2, zone: .topEdge)], device: trackpad)
        guard case .waiting? = events(b, tap(2, at: 0.02, 0.97, from: 0)).last else { return XCTFail("corner in the top edge") }
        XCTAssertEqual(fired(b, tap(2, at: 0.02, 0.97, from: 0.2)), [.trackpadDoubleTap(fingers: 2, zone: .topLeftCorner)],
                       "the double tap carries the zone of the first tap; RuleIndex finds the top edge rule")
    }

    func testTheWaitRunningOutFiresTheSingleTapOnce() {
        let a = arbiter([tap2, double2])
        _ = events(a, tap(2, from: 0))
        let token = try! XCTUnwrap(a.waitingToken)
        XCTAssertEqual(a.expireWaitingTap(token: token), [.resolved(tap2)])
        XCTAssertEqual(a.expireWaitingTap(token: token), [], "once")
        XCTAssertEqual(a.expireWaitingTap(token: token + 1), [], "a token that never waited")
    }

    func testOnlyADoubleTapRuleMeansALoneTapFiresNothing() {
        let a = arbiter([double2])
        XCTAssertEqual(fired(a, tap(2, from: 0)), [])
        XCTAssertEqual(fired(a, tap(2, from: 1) + tap(2, from: 1.2)), [double2])
    }

    func testTapThenDragFiresTheTapAtTheFrameThatShowsTheDrag() {
        let a = arbiter([.trackpadTap(fingers: 1), .trackpadDoubleTap(fingers: 1)], device: trackpad)
        var list = events(a, tap(1, at: 0.5, 0.5, from: 0))
        guard case .waiting? = list.last else { return XCTFail("\(list)") }
        // The second touch lands in time and drags: the tap fires at the frame where it moved too far.
        list = []
        for i in 0..<20 {
            list += a.processEvents(TouchFrame(timestamp: 0.15 + Double(i) * 0.01,
                                               touches: [TouchPoint(id: 9, x: 0.5 + Double(i) * 0.01, y: 0.5, phase: .touching)], pressed: false))
        }
        list += a.processEvents(TouchFrame(timestamp: 0.4, touches: []))
        XCTAssertEqual(list, [.resolved(.trackpadTap(fingers: 1))])
        XCTAssertNil(a.waitingToken)
    }

    func testTheTimerDoesNotDecideWhileASecondTouchIsUnderWay() {
        let a = arbiter([tap2, double2])
        _ = events(a, tap(2, from: 0))
        let token = try! XCTUnwrap(a.waitingToken)
        _ = a.processEvents(TouchFrame(timestamp: 0.2, touches: fingers(2, at: 0.4, 0.5), pressed: false))
        XCTAssertEqual(a.expireWaitingTap(token: token), [], "the second touch decides")
        _ = a.processEvents(TouchFrame(timestamp: 0.23, touches: fingers(2, at: 0.4, 0.5), pressed: false))
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 0.26, touches: [])), [.fired(double2)])
    }

    func testAnotherGestureAfterATapFiresTheTapFirst() {
        let swipe = Trigger.trackpadSwipe(fingers: 3, direction: .up)
        let a = arbiter([tap2, double2, swipe])
        _ = events(a, tap(2, from: 0))
        var list: [GestureEvent] = []
        for i in 0..<20 {
            list += a.processEvents(TouchFrame(timestamp: 0.15 + Double(i) * 0.01,
                                               touches: fingers(3, at: 0.3, 0.3 + Double(i) * 0.02), pressed: false))
        }
        XCTAssertEqual(list, [.resolved(tap2), .fired(swipe)])
    }

    func testAOneFingerTapThenATwoFingerTap() {
        let tap1 = Trigger.trackpadTap(fingers: 1)
        let a = arbiter([tap1, .trackpadDoubleTap(fingers: 1), tap2])
        XCTAssertEqual(fired(a, tap(1, from: 0) + tap(2, from: 0.15)), [tap1, tap2])
    }

    func testResetConfigureAndDropForgetTheWaitingTap() {
        for end in ["reset", "configure", "drop"] {
            let a = arbiter([tap2, double2])
            _ = events(a, tap(2, from: 0))
            let token = try! XCTUnwrap(a.waitingToken, end)
            switch end {
            case "reset": a.reset()
            case "configure": a.configure(activeTriggers: [tap2, double2], settings: settings)
            default: a.dropWaitingTap()
            }
            XCTAssertEqual(a.expireWaitingTap(token: token), [], end)
            XCTAssertEqual(fired(a, tap(2, from: 0.2)), [tap2], "\(end): the next tap is a first tap again, never a double tap")
        }
    }

    func testAGoneDeviceTakesItsWaitingTapWithIt() {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: [tap2, double2], settings: settings)
        sessions.setDevices([trackpad])
        let frames = tap(2, from: 0).map { var f = $0; f.device = trackpad.id; return f }
        var list: [GestureEvent] = []
        for frame in frames { list += sessions.processEvents(frame) { _ in true } }
        guard case .waiting(_, let token, _)? = list.last else { return XCTFail("\(list)") }
        sessions.setDevices([])
        XCTAssertEqual(sessions.expireWaitingTap(device: trackpad.id, token: token), [])
        XCTAssertTrue(sessions.expireWaitingTaps().isEmpty)
    }

    func testTimeGoingBackwardsDuringTheSecondTouchFiresTheFirstTapOnly() {
        let a = arbiter([tap2, double2])
        _ = events(a, tap(2, from: 1))
        var list = a.processEvents(TouchFrame(timestamp: 1.2, touches: fingers(2, at: 0.4, 0.5), pressed: false))
        list += a.processEvents(TouchFrame(timestamp: 1.1, touches: fingers(2, at: 0.4, 0.5), pressed: false))
        list += a.processEvents(TouchFrame(timestamp: 1.3, touches: []))
        XCTAssertEqual(list, [.resolved(tap2)])
    }
}

/// Corner and edge zones (#55, ADR-0039).
final class BorderZoneTests: XCTestCase {
    private let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)

    func testStripsInMillimetresAndTheFallback() {
        let zones = TapZoneSettings()
        let mm = zones.border(for: trackpad)
        XCTAssertEqual(mm.x, zones.edgeWidthMM / 160, accuracy: 1e-12)
        XCTAssertEqual(mm.y, zones.edgeWidthMM / 115, accuracy: 1e-12)
        XCTAssertEqual(zones.border(for: nil), TapZone.Border(x: zones.edgeWidthFallback, y: zones.edgeWidthFallback))
        XCTAssertEqual(zones.border(for: TouchDevice(id: 1, kind: .unknown)), zones.border(for: nil))
        // A tiny surface never gets strips wider than a quarter of it.
        XCTAssertEqual(zones.border(for: TouchDevice(id: 1, kind: .magicMouse, width: 20, height: 20)), TapZone.Border(x: 0.25, y: 0.25))
    }

    func testWhereAPointIs() {
        let b = TapZone.Border(x: 0.1, y: 0.1)
        func zone(_ x: Double, _ y: Double) -> TapZone? { TapZone.zone(x: x, y: y, precision: .border, border: b) }
        XCTAssertEqual(zone(0.05, 0.95), .topLeftCorner)
        XCTAssertEqual(zone(0.95, 0.95), .topRightCorner)
        XCTAssertEqual(zone(0.05, 0.05), .bottomLeftCorner)
        XCTAssertEqual(zone(0.95, 0.05), .bottomRightCorner)
        // On an edge outside the corners: the half of the edge, so its quarter stays known (ADR-0039).
        XCTAssertEqual(zone(0.5, 0.95), .topEdgeRight)
        XCTAssertEqual(zone(0.49, 0.95), .topEdgeLeft)
        XCTAssertEqual(zone(0.5, 0.05), .bottomEdgeRight)
        XCTAssertEqual(zone(0.3, 0.05), .bottomEdgeLeft)
        XCTAssertEqual(zone(0.05, 0.5), .leftEdgeLower)
        XCTAssertEqual(zone(0.05, 0.7), .leftEdgeUpper)
        XCTAssertEqual(zone(0.95, 0.5), .rightEdgeLower)
        XCTAssertEqual(zone(0.95, 0.61), .rightEdgeUpper)
        XCTAssertEqual(zone(0.05, 0.6), .leftEdgeLower, "on the part line: lower, as for parts")
        XCTAssertEqual(zone(0.3, 0.8), .topLeft, "inside: the quarter")
        XCTAssertEqual(zone(0.1, 0.5), .leftEdgeLower, "on the strip's inner border: inside")
        XCTAssertEqual(zone(0.1 + 1e-9, 0.5), .bottomLeft)
        XCTAssertEqual(zone(0.5, 0.9), .topEdgeRight)
        XCTAssertEqual(TapZone.leftEdgeUpper.named, .leftEdge)
        XCTAssertEqual(TapZone.topEdgeRight.named, .topEdge)
        XCTAssertEqual(TapZone.topLeftCorner.named, .topLeftCorner)
    }

    func testLandingZonesAreNeverInARule() throws {
        XCTAssertTrue(TapZone.landingZones.allSatisfy { !TapZone.allCases.contains($0) && $0.isLanding })
        XCTAssertFalse(TapZone.allCases.contains { $0.isLanding })
        XCTAssertEqual(TapZone.allCases.count, 14)
        XCTAssertEqual(TriggerCatalog.tapZoneChoices.count, 15, "the picker: whole trackpad and the 14 zones")
        // Read like an unknown zone: the trigger cannot be read, so the rule is unreadable (ADR-0030).
        for landing in TapZone.landingZones {
            let json = #"{"trackpadTap": {"fingers": 3, "zone": "\#(landing.rawValue)"}}"#
            XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), landing.rawValue)
        }
        // Written as the edge.
        let written = String(decoding: try JSONEncoder().encode(Trigger.trackpadTap(fingers: 1, zone: .leftEdgeUpper)), as: UTF8.self)
        XCTAssertTrue(written.contains(#""zone":"leftEdge""#), written)
        XCTAssertEqual(Trigger.trackpadTap(fingers: 2, zone: .rightEdgeLower).title, "2-finger tap on the right edge")
        XCTAssertEqual(Trigger.trackpadDoubleTap(fingers: 2, zone: .topEdgeLeft).title, "2-finger double tap on the top edge")
        XCTAssertEqual(TapZone.bottomEdgeLeft.title, "bottom edge")
    }

    func testEveryZoneLiesInTheZonesOfItsChain() {
        // Sample the whole surface: a point's zone at every precision is in the chain of its most precise zone.
        let b = TapZone.Border(x: 0.1, y: 0.12)
        for x in stride(from: 0.0, through: 1.0, by: 0.025) {
            for y in stride(from: 0.0, through: 1.0, by: 0.025) {
                let finest = TapZone.zone(x: x, y: y, precision: .border, border: b)!
                let chain = [finest] + finest.lessSpecificZones
                for precision in [TapZone.Precision.part, .quarter] {
                    let coarse = TapZone.zone(x: x, y: y, precision: precision, border: b)!
                    // Every point keeps its quarter and part, on an edge too (ADR-0039).
                    XCTAssertTrue(chain.contains(coarse), "(\(x), \(y)): \(finest) → \(coarse)")
                }
                for edge in [TapZone.topEdge, .bottomEdge, .leftEdge, .rightEdge] where isIn(edge, x, y, b) {
                    XCTAssertTrue(chain.contains(edge), "(\(x), \(y)) lies in \(edge)")
                }
            }
        }
    }

    private func isIn(_ edge: TapZone, _ x: Double, _ y: Double, _ b: TapZone.Border) -> Bool {
        switch edge {
        case .topEdge: return y >= 1 - b.y
        case .bottomEdge: return y <= b.y
        case .leftEdge: return x <= b.x
        case .rightEdge: return x >= 1 - b.x
        default: return false
        }
    }

    func testChains() {
        XCTAssertEqual(TapZone.topLeftCorner.lessSpecificZones, [.topEdge, .leftEdge, .topLeft, .upper])
        XCTAssertEqual(TapZone.bottomRightCorner.lessSpecificZones, [.bottomEdge, .rightEdge, .bottomRight, .lower])
        XCTAssertEqual(TapZone.topEdge.lessSpecificZones, [.upper])
        XCTAssertEqual(TapZone.bottomEdge.lessSpecificZones, [.lower])
        XCTAssertEqual(TapZone.leftEdge.lessSpecificZones, [])
        XCTAssertEqual(TapZone.leftEdgeUpper.lessSpecificZones, [.leftEdge, .topLeft, .upper])
        XCTAssertEqual(TapZone.rightEdgeLower.lessSpecificZones, [.rightEdge, .bottomRight, .lower])
        XCTAssertEqual(TapZone.topEdgeRight.lessSpecificZones, [.topEdge, .topRight, .upper])
        XCTAssertEqual(TapZone.bottomEdgeLeft.lessSpecificZones, [.bottomEdge, .bottomLeft, .lower])
        XCTAssertEqual(TapZone.topLeft.lessSpecificZones, [.upper])
        XCTAssertEqual(TapZone.upper.lessSpecificZones, [])
        XCTAssertEqual(TapZone.topLeftCorner.enclosing, .topLeft)
        XCTAssertNil(TapZone.rightEdge.enclosing)
        XCTAssertEqual(Trigger.trackpadDoubleTap(fingers: 2, zone: .topRightCorner).matchChain, [
            .trackpadDoubleTap(fingers: 2, zone: .topRightCorner), .trackpadDoubleTap(fingers: 2, zone: .topEdge),
            .trackpadDoubleTap(fingers: 2, zone: .rightEdge), .trackpadDoubleTap(fingers: 2, zone: .topRight),
            .trackpadDoubleTap(fingers: 2, zone: .upper), .trackpadDoubleTap(fingers: 2)
        ])
        XCTAssertEqual(Trigger.trackpadSwipe(fingers: 3, direction: .up).matchChain, [.trackpadSwipe(fingers: 3, direction: .up)])
        XCTAssertEqual(TapZone.allCases.filter { $0.precision == .border }.count, 8)
    }

    /// Every 0.04 of the surface, plus each side of the split lines and of every strip border the three
    /// devices have (12 mm of 160, 115, 120 and 75 mm; 10% when the size is unknown).
    static let gridLine: [Double] = {
        var values = Set(stride(from: 0.0, through: 1.0, by: 0.04).map { ($0 * 1e6).rounded() / 1e6 })
        values.insert(1)
        let strips = [12.0 / 160, 12.0 / 115, 12.0 / 120, 12.0 / 75, 0.1]
        for line in [TapZone.splitX, TapZone.splitY] + strips + strips.map({ 1 - $0 }) {
            values.formUnion([line - 0.001, line, line + 0.001])
        }
        return values.sorted()
    }()

    /// Review of #55, blocker 1: a tap's fallback is decided by where it landed, never by which other rules
    /// exist. For every point of a grid, on both trackpad sizes and on a device of unknown size, and for every
    /// set of other zoned rules with as many fingers (parts, quarters, corners and edges, any mix, limited to
    /// another app so they only change how precisely the tap is reported): a rule for a quarter, a part or the
    /// whole trackpad matches exactly when it matched before #55, where its quarter and part come from the
    /// point alone.
    func testQuarterPartAndWholeRulesMatchAsBeforeWhateverElseIsArmed() {
        let devices: [TouchDevice?] = [TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115),
                                       TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75), nil]
        let others: [[TapZone]] = [[], [.upper], [.topLeft], [.bottomRightCorner], [.leftEdge], [.topEdge],
                                   [.upper, .rightEdge], [.bottomLeft, .topLeftCorner, .bottomEdge],
                                   [.lower, .topRight, .leftEdge, .rightEdge, .topEdge, .bottomEdge, .topLeftCorner]]
        let ruled: [TapZone?] = [nil, .upper, .lower, .topLeft, .topRight, .bottomLeft, .bottomRight]
        let settings = GestureSettings()
        var checked = 0
        for device in devices {
            // What a 3-finger tap at each point fires, by the arbiter armed with a rule set: the arbiter of a
            // rule set differs from another's only by its precision, so one arbiter per precision is enough.
            var firedAt: [TapZone.Precision: [Trigger]] = [:]
            for zone in ruled {
                let rule = Rule(name: "the rule", trigger: .trackpadTap(fingers: 3, zone: zone), actions: [.hideFrontApp])
                for other in others {
                    let extra = other.map { Rule(name: "other", trigger: .trackpadTap(fingers: 3, zone: $0),
                                                 onlyInApps: ["other.app"], actions: [.hideFrontApp]) }
                    let index = RuleIndex(rules: [rule] + extra, excludedApps: [])
                    let precision = index.activeTriggers.map { $0.tapZone?.precision ?? .none }.max() ?? .none
                    if firedAt[precision] == nil {
                        let arbiter = GestureArbiter(settings: settings, device: device)
                        arbiter.configure(activeTriggers: index.activeTriggers, settings: settings)
                        var list: [Trigger] = []
                        var t = 0.0
                        for x in Self.gridLine {
                            for y in Self.gridLine {
                                let touches = (1...3).map { TouchPoint(id: $0, x: x, y: y) }
                                let fired = [TouchFrame(timestamp: t, touches: touches), TouchFrame(timestamp: t + 0.05, touches: touches),
                                             TouchFrame(timestamp: t + 0.1, touches: [])].flatMap { arbiter.process($0) }
                                t += 1
                                guard fired.count == 1 else { return XCTFail("(\(x), \(y)): \(fired)") }
                                list.append(fired[0])
                            }
                        }
                        firedAt[precision] = list
                    }
                    var fired = firedAt[precision]!.makeIterator()
                    for x in Self.gridLine {
                        for y in Self.gridLine {
                            let tap = fired.next()!
                            // Before #55: a quarter and a part come from the split lines, nothing else.
                            let upper = y > TapZone.splitY, right = x >= TapZone.splitX
                            let quarter: TapZone = upper ? (right ? .topRight : .topLeft) : (right ? .bottomRight : .bottomLeft)
                            let part: TapZone = upper ? .upper : .lower
                            let matchedBefore = zone == nil || zone == quarter || zone == part
                            let matched = index.match(tap, frontBundleID: "front.app")?.name == "the rule"
                            if matched != matchedBefore {
                                return XCTFail("(\(x), \(y)) on \(device?.kind.rawValue ?? "unknown"), rule \(zone?.rawValue ?? "whole"), "
                                               + "others \(other): fired \(tap), matched \(matched), before \(matchedBefore)")
                            }
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 3 * Self.gridLine.count * Self.gridLine.count * 7 * 9)
    }

    /// The same for double taps: whether a tap waits depends only on where it landed.
    func testADoubleTapRuleForAPartMakesTapsWaitOnItsEdgesToo() {
        let trackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
        let a = GestureArbiter(settings: GestureSettings(), device: trackpad)
        a.configure(activeTriggers: [.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2, zone: .upper),
                                     .trackpadTap(fingers: 2, zone: .bottomRightCorner)], settings: GestureSettings())
        for (x, y) in [(0.02, 0.8), (0.98, 0.8), (0.3, 0.98), (0.02, 0.98)] {
            let touches = [TouchPoint(id: 1, x: x, y: y, phase: .touching), TouchPoint(id: 2, x: x, y: y, phase: .touching)]
            let events = [TouchFrame(timestamp: 0, touches: touches, pressed: false), TouchFrame(timestamp: 0.05, touches: touches, pressed: false),
                          TouchFrame(timestamp: 0.1, touches: [])].flatMap { a.processEvents($0) }
            guard case .waiting? = events.last else { return XCTFail("(\(x), \(y)) is in the upper part: \(events)") }
            a.dropWaitingTap()
        }
    }

    func testTheMostSpecificRuleWinsAlongTheChain() {
        let corner = Rule(name: "corner", trigger: .trackpadTap(fingers: 1, zone: .topLeftCorner), onlyInApps: ["a.only"], actions: [.hideFrontApp])
        let edge = Rule(name: "edge", trigger: .trackpadTap(fingers: 1, zone: .leftEdge), actions: [.hideFrontApp])
        let whole = Rule(name: "whole", trigger: .trackpadTap(fingers: 1), actions: [.hideFrontApp])
        let index = RuleIndex(rules: [whole, edge, corner], excludedApps: [])
        let tap = Trigger.trackpadTap(fingers: 1, zone: .topLeftCorner)
        XCTAssertEqual(index.match(tap, frontBundleID: "a.only")?.name, "corner")
        XCTAssertEqual(index.match(tap, frontBundleID: "b.other")?.name, "edge", "the corner rule is for another app: its edge")
        XCTAssertEqual(index.match(.trackpadTap(fingers: 1, zone: .topEdge), frontBundleID: nil)?.name, "whole")
        let onlyCorner = RuleIndex(rules: [corner], excludedApps: [])
        XCTAssertEqual(onlyCorner.unmatched(tap, frontBundleID: "b.other"), .onlyInOtherApps)
        XCTAssertEqual(onlyCorner.unmatched(.trackpadTap(fingers: 1, zone: .bottomEdge), frontBundleID: nil), .noRule)
    }

    func testAZonedDoubleTapRuleArmsAZonedTapRecognizer() {
        let a = GestureArbiter(settings: GestureSettings())
        a.configure(activeTriggers: [.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2, zone: .rightEdge)], settings: GestureSettings())
        XCTAssertEqual((a.recognizers.first as? TapRecognizer)?.zonePrecision, .border)
    }

    // MARK: - Format (ADR-0004)

    func testDoubleTapJSON() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadDoubleTap(fingers: 2)), as: UTF8.self),
                       #"{"trackpadDoubleTap":{"fingers":2}}"#)
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadDoubleTap(fingers: 1, zone: .bottomLeftCorner)), as: UTF8.self),
                       #"{"trackpadDoubleTap":{"fingers":1,"zone":"bottomLeftCorner"}}"#)
        let hand = #"{"trackpadDoubleTap": {"fingers": 3, "zone": "topEdge"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(hand.utf8)), .trackpadDoubleTap(fingers: 3, zone: .topEdge))
        for zone in TapZone.allCases {
            for trigger in [Trigger.trackpadTap(fingers: 1, zone: zone), .trackpadDoubleTap(fingers: 1, zone: zone)] {
                XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: try JSONEncoder().encode(trigger)), trigger)
            }
        }
        // Files written before #55 read exactly as before.
        let old = #"{"trackpadTap": {"fingers": 4, "zone": "upper"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(old.utf8)), .trackpadTap(fingers: 4, zone: .upper))
    }

    func testTheDoubleTapIntervalIsAnOptionalSetting() throws {
        let old = try JSONDecoder().decode(GestureSettings.self, from: Data(#"{"tapMaxDuration": 0.2}"#.utf8))
        XCTAssertEqual(old.doubleTapInterval, GestureSettings().doubleTapInterval)
        XCTAssertEqual(old.tapMaxDuration, 0.2)
        var changed = GestureSettings()
        changed.doubleTapInterval = 0.45
        XCTAssertEqual(try JSONDecoder().decode(GestureSettings.self, from: try JSONEncoder().encode(changed)).doubleTapInterval, 0.45)
        XCTAssertEqual(GestureSettings().doubleTapInterval, 0.3)
    }

    func testFingerprintsTellATapFromADoubleTap() {
        let tap = Rule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "x",
                       trigger: .trackpadTap(fingers: 2), actions: [.runShell(command: "true")])
        var double = tap
        double.trigger = .trackpadDoubleTap(fingers: 2)
        XCTAssertNotEqual(tap.fingerprint, double.fingerprint)
    }

    // MARK: - Texts and the editor

    func testTitles() {
        XCTAssertEqual(Trigger.trackpadTap(fingers: 1).title, "1-finger tap")
        XCTAssertEqual(Trigger.trackpadTap(fingers: 2, zone: .topEdge).title, "2-finger tap on the top edge")
        XCTAssertEqual(Trigger.trackpadTap(fingers: 1, zone: .bottomRightCorner).title, "1-finger tap in the bottom right corner")
        XCTAssertEqual(Trigger.trackpadDoubleTap(fingers: 2).title, "2-finger double tap")
        XCTAssertEqual(Trigger.trackpadDoubleTap(fingers: 3, zone: .upper).title, "3-finger double tap on the upper part")
        XCTAssertEqual(TriggerCatalog.tapZoneTitle(.leftEdge), "Left edge")
        XCTAssertEqual(TriggerCatalog.tapZoneTitle(.topRightCorner), "Top right corner")
        XCTAssertEqual(Rule(name: "z", trigger: .trackpadDoubleTap(fingers: 2), actions: [.hideFrontApp]).sentence,
                       "When 2-finger double tap in any app, do Hide app")
    }

    func testTheDoubleTapCheckbox() {
        let tap = Trigger.trackpadTap(fingers: 3, zone: .leftEdge)
        XCTAssertFalse(tap.isDoubleTap)
        XCTAssertEqual(tap.withDoubleTap(true), .trackpadDoubleTap(fingers: 3, zone: .leftEdge))
        XCTAssertEqual(tap.withDoubleTap(true).withDoubleTap(false), tap)
        XCTAssertEqual(tap.withDoubleTap(true).withTapZone(.upper), .trackpadDoubleTap(fingers: 3, zone: .upper))
        XCTAssertTrue(Trigger.trackpadDoubleTap(fingers: 1).acceptsTapZone)
        XCTAssertEqual(Trigger.trackpadDoubleTap(fingers: 1, zone: .upper).withoutZone, .trackpadDoubleTap(fingers: 1))
        let swipe = Trigger.trackpadSwipe(fingers: 3, direction: .up)
        XCTAssertEqual(swipe.withDoubleTap(true), swipe)
        XCTAssertEqual(TriggerCatalog.group(of: .trackpadDoubleTap(fingers: 2)), .tap)
        XCTAssertEqual(GestureKind(.trackpadDoubleTap(fingers: 2)), .tap(fingers: 2))
    }
}

/// The Touch Visualizer with 1-2 finger taps and double taps (#55).
final class TapVisualizerTests: XCTestCase {
    private let settings = GestureSettings()
    private let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)

    private func live(_ t: Double, _ points: [(Double, Double)], pressed: Bool = false) -> TouchFrame {
        TouchFrame(timestamp: t, touches: points.enumerated().map { TouchPoint(id: $0.offset + 1, x: $0.element.0, y: $0.element.1, phase: .touching) },
                   device: 7, pressed: points.isEmpty ? nil : pressed)
    }

    private func diagnostics(_ rules: Set<Trigger>) -> TouchDiagnostics {
        let d = TouchDiagnostics(settings: settings)
        d.setDevices([trackpad])
        d.configure(realTriggers: rules, settings: settings)
        return d
    }

    func testOneFingerTapsAreCheckedOnlyWithAOneFingerRule() {
        XCTAssertFalse(TouchDiagnostics.checkedTriggers.contains { $0.withTapZone(nil) == .trackpadTap(fingers: 1) })
        XCTAssertTrue(TouchDiagnostics.checkedTriggers(for: [.trackpadDoubleTap(fingers: 1)]).contains(.trackpadTap(fingers: 1)))
        XCTAssertTrue(TouchDiagnostics.checkedTriggers(for: [.trackpadTap(fingers: 1, zone: .upper)]).contains(.trackpadTap(fingers: 1)))
        XCTAssertFalse(TouchDiagnostics.checkedTriggers(for: [.trackpadTap(fingers: 3)]).contains { $0.isDoubleTap }, "never double taps")
        XCTAssertTrue(TouchDiagnostics.checkedTriggers(for: [.trackpadTap(fingers: 3, zone: .leftEdge)])
            .contains(.trackpadTap(fingers: 3, zone: .topLeftCorner)), "zoned to the corners when a rule uses a border zone")
    }

    func testPointingStaysQuietWithAOneFingerTapRule() {
        let d = diagnostics([.trackpadTap(fingers: 1)])
        // The pointer moves across the middle and the finger lifts: no verdict.
        let frames = (0..<20).map { live(Double($0) * 0.01, [(0.4 + Double($0) * 0.01, 0.5)]) } + [live(0.2, [])]
        XCTAssertNil(frames.map { d.observe($0, real: .none) }.last?.latest)
        // A finger resting a second: still pointing.
        let rest = (0..<100).map { live(1 + Double($0) * 0.01, [(0.5, 0.5)]) } + [live(2, [])]
        XCTAssertNil(rest.map { d.observe($0, real: .none) }.last?.latest)
    }

    func testAClickSaysItWasAClick() {
        let d = diagnostics([.trackpadTap(fingers: 1)])
        let frames = [live(0, [(0.5, 0.5)]), live(0.03, [(0.5, 0.5)], pressed: true), live(0.06, [(0.5, 0.5)]), live(0.09, [])]
        let verdict = frames.map { d.observe($0, real: .none) }.last?.latest?.verdict
        XCTAssertEqual(verdict?.headline, "Nothing recognized: the finger did not make a tap.")
        XCTAssertEqual(verdict?.misses.first?.miss, .tapClicked)
        XCTAssertEqual(verdict?.misses.first?.miss.message, "The trackpad was clicked, so it was not a tap.")
    }

    func testAWaitingTapGetsItsVerdictWhenItFires() {
        let d = diagnostics([.trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 2)])
        let tap = Trigger.trackpadTap(fingers: 2)
        _ = d.observe(live(0, [(0.4, 0.5), (0.45, 0.5)]), real: .none)
        let lifted = d.observe(live(0.06, []), real: TouchDiagnostics.Real(waiting: true))
        XCTAssertNil(lifted.latest, "waiting: no verdict yet")
        let late = d.lateTap(tap, outcome: .ran(rule: "Copy"), device: 7)
        XCTAssertEqual(late.latest, SessionVerdict(session: 1, fingers: 2, verdict: .handled(tap, .ran(rule: "Copy"))))
        XCTAssertEqual(d.lateTap(tap, outcome: .ran(rule: "Copy"), device: 7).latest?.session, 1, "once: nothing changes")

        // Resolved by the next touch: the verdict goes to the session that waited.
        _ = d.observe(live(1, [(0.4, 0.5), (0.45, 0.5)]), real: .none)
        _ = d.observe(live(1.06, []), real: TouchDiagnostics.Real(waiting: true))
        let next = d.observe(live(1.5, [(0.4, 0.5), (0.45, 0.5), (0.5, 0.5)]),
                             real: TouchDiagnostics.Real(late: (tap, .noRule)))
        XCTAssertEqual(next.latest?.session, 2)
        XCTAssertEqual(next.latest?.verdict, .unarmed(tap, nil))

        // A double tap: its verdict is the second touch's.
        let double = Trigger.trackpadDoubleTap(fingers: 2)
        _ = d.observe(live(2.06, []), real: .none)
        _ = d.observe(live(3, [(0.4, 0.5), (0.45, 0.5)]), real: .none)
        _ = d.observe(live(3.06, []), real: TouchDiagnostics.Real(waiting: true))
        _ = d.observe(live(3.2, [(0.4, 0.5), (0.45, 0.5)]), real: .none)
        let fired = d.observe(live(3.26, []), real: TouchDiagnostics.Real(fired: (double, .ran(rule: "Zoom"))))
        XCTAssertEqual(fired.latest, SessionVerdict(session: 5, fingers: 2, verdict: .handled(double, .ran(rule: "Zoom")),
                                                    checked: .trackpadTap(fingers: 2, zone: .bottomLeft)),
                       "with the tap the check itself saw in the second touch (#79)")
        XCTAssertEqual(d.lateTap(tap, outcome: .ran(rule: "Copy"), device: 7).latest?.session, 5, "the first touch never fires late")
    }

    /// Review of #55, item 4 (a): a tap that waited and got no second tap gets a verdict in its own place,
    /// and its entry goes.
    func testAWaitThatEndsWithNothingSaysSo() {
        let d = diagnostics([.trackpadDoubleTap(fingers: 2, zone: .upper)])
        let tap = Trigger.trackpadTap(fingers: 2, zone: .topLeft)
        _ = d.observe(live(0, [(0.4, 0.8), (0.45, 0.8)]), real: .none)
        XCTAssertNil(d.observe(live(0.06, []), real: TouchDiagnostics.Real(waiting: true)).latest)
        let update = d.expiredTap(tap, device: 7)
        XCTAssertEqual(update.latest, SessionVerdict(session: 1, fingers: 2, verdict: .noSecondTap(tap)))
        XCTAssertEqual(update.latest?.verdict.headline,
                       "2-finger tap on the top left quarter: Dexterity waited for a second tap, but none came, and no rule uses this tap alone.")
        XCTAssertEqual(update.latest?.verdict.trigger, tap)
        // The entry is gone: a late report changes nothing.
        XCTAssertEqual(d.lateTap(tap, outcome: .ran(rule: "x"), device: 7).latest?.verdict, .noSecondTap(tap))
        // Ended by the next touch.
        _ = d.observe(live(1, [(0.4, 0.8), (0.45, 0.8)]), real: .none)
        _ = d.observe(live(1.06, []), real: TouchDiagnostics.Real(waiting: true))
        let next = d.observe(live(1.2, [(0.4, 0.8), (0.45, 0.8), (0.5, 0.8)]), real: TouchDiagnostics.Real(expired: tap))
        XCTAssertEqual(next.latest, SessionVerdict(session: 2, fingers: 2, verdict: .noSecondTap(tap)))
    }

    /// Review of #55, item 4 (b): with no rule for a single one-finger tap (only a double-tap one), a
    /// one-finger tap is ordinary tap to click: no verdict. With a single one, it gets one.
    func testOneFingerTapsGetNoVerdictWithoutASingleTapRule() {
        let frames = [live(0, [(0.5, 0.3)]), live(0.03, [(0.5, 0.3)]), live(0.06, [])]
        let onlyDouble = diagnostics([.trackpadDoubleTap(fingers: 1, zone: .topLeftCorner)])
        XCTAssertNil(frames.map { onlyDouble.observe($0, real: .none) }.last?.latest)
        let single = diagnostics([.trackpadTap(fingers: 1, zone: .topLeftCorner)])
        XCTAssertEqual(frames.map { single.observe($0, real: .none) }.last?.latest?.verdict,
                       .unarmed(.trackpadTap(fingers: 1, zone: .bottomRight), nil))
    }

    func testBorderZonesAreDrawnOnlyWhenARuleUsesThem() {
        XCTAssertFalse(diagnostics([.trackpadTap(fingers: 3, zone: .upper)]).observe(live(0, [(0.5, 0.5)]), real: .none).borderZones)
        XCTAssertTrue(diagnostics([.trackpadDoubleTap(fingers: 2, zone: .bottomEdge)]).observe(live(0, [(0.5, 0.5)]), real: .none).borderZones)
        XCTAssertTrue(TouchSurface(device: trackpad, settings: settings).borderZoneLines.isEmpty)
        let lines = TouchSurface(device: trackpad, settings: settings, borderZones: true).borderZoneLines
        XCTAssertEqual(lines.count, 4, "one line along each edge's strip")
        let strip = settings.taps.zones.edgeWidthMM / 160
        XCTAssertTrue(lines.contains { abs($0.from.x - strip) < 1e-9 && abs($0.to.x - strip) < 1e-9 })
    }

    func testTheNewMissesSpeakPlainly() {
        XCTAssertEqual(GestureMiss.tapFingerMoved(limit: 2, inMillimetres: true).message,
                       "A finger moved more than 2.0 mm, too far for a tap with one or two fingers.")
        XCTAssertEqual(GestureMiss.tapTooLarge.message, "The contact was larger than a finger, like a palm, so it was not a tap.")
        XCTAssertEqual(GestureMiss.tapNoContact.message, "A finger only came near the trackpad and never pressed on it.")
        Loc.$override.withValue("de") {
            XCTAssertEqual(GestureMiss.tapClicked.message, "Das Trackpad wurde geklickt, daher war es kein Tippen.")
        }
    }
}
