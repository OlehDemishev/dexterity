import XCTest
@testable import DexterityCore

/// Holds with 2–5 fingers and taps beside 1–3 resting fingers (#57, ADR-0043). There are no real recordings of
/// either yet: the frames here are made up, and the fixtures of real taps, swipes, scrolls and resting hands are
/// replayed with every new trigger armed.
final class RestTests: XCTestCase {
    private let settings = GestureSettings()
    static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    static let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
    static let magicMouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 70)
    static let devices: [TouchDevice?] = [nil, magicTrackpad, builtIn]

    /// One finger: where it lands, when it lands and lifts, and how it moves (x, y offsets at a time, in
    /// fractions of the trackpad).
    struct Finger {
        var id: Int
        var x: Double
        var y = 0.5
        var down = 0.0
        var up: Double
        var size: Double?
        var move: (Double) -> (Double, Double) = { _ in (0, 0) }
        /// The finger's phase at a time, in live frames.
        var phase: (Double) -> TouchPhase = { _ in .touching }
    }

    /// Frames 10 ms apart from the first landing to the last lift, then a frame without fingers. `live`: every
    /// finger touching and no button down, as the trackpad module hands frames over while 1–2 finger taps,
    /// holds or taps beside resting fingers are armed.
    static func frames(_ fingers: [Finger], live: Bool = true, step: Double = 0.01) -> [TouchFrame] {
        let start = fingers.map(\.down).min() ?? 0, end = fingers.map(\.up).max() ?? 0
        var frames: [TouchFrame] = []
        var i = 0
        while true {
            let t = start + Double(i) * step
            guard t < end - 1e-9 else { break }
            let touches = fingers.filter { $0.down <= t + 1e-9 && t < $0.up - 1e-9 }.map { f -> TouchPoint in
                let (dx, dy) = f.move(t)
                return TouchPoint(id: f.id, x: f.x + dx, y: f.y + dy, size: f.size, phase: live ? f.phase(t) : nil)
            }
            frames.append(TouchFrame(timestamp: t, touches: touches, pressed: live ? false : nil))
            i += 1
        }
        frames.append(TouchFrame(timestamp: end, touches: []))
        return frames
    }

    /// `count` fingers in a row 0.06 apart, landing `spread` seconds apart in all, resting until `until`.
    static func hand(_ count: Int, until: Double, spread: Double = 0, x: Double = 0.3, y: Double = 0.5,
                     size: Double? = nil) -> [Finger] {
        (0..<count).map { i in
            Finger(id: i + 1, x: x + Double(i) * 0.06, y: y, down: count > 1 ? spread * Double(i) / Double(count - 1) : 0,
                   up: until, size: size)
        }
    }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil, settings: GestureSettings? = nil) -> GestureArbiter {
        let s = settings ?? self.settings
        let arbiter = GestureArbiter(settings: s, device: device)
        arbiter.configure(activeTriggers: triggers, settings: s)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        frames.flatMap { arbiter.process($0) }
    }

    /// The fired triggers with the timestamp of the frame that fired them.
    private func timed(_ arbiter: GestureArbiter, _ frames: [TouchFrame]) -> [(Double, Trigger)] {
        frames.flatMap { frame in arbiter.process(frame).map { (frame.timestamp, $0) } }
    }

    private func holdRecognizer(_ fingers: Int, device: TouchDevice? = nil, _ frames: [TouchFrame]) -> HoldRecognizer {
        let recognizer = HoldRecognizer(fingers: fingers, device: device, settings: settings)
        recognizer.begin(at: frames[0])
        for frame in frames.dropFirst() {
            if frame.touches.isEmpty { recognizer.end(at: frame.timestamp) } else { recognizer.update(with: frame) }
        }
        return recognizer
    }

    private static let holds = Set((2...5).map { Trigger.trackpadHold(fingers: $0) })

    // MARK: - Holds

    func testAHoldFiresOnceWhileTheFingersAreDown() {
        for device in Self.devices {
            for n in 2...5 {
                let frames = Self.frames(Self.hand(n, until: 1.2))
                let fired = timed(arbiter([.trackpadHold(fingers: n)], device: device), frames)
                XCTAssertEqual(fired.map(\.1), [.trackpadHold(fingers: n)], "\(n), \(String(describing: device?.kind))")
                let at = fired.first?.0 ?? 0
                XCTAssertGreaterThanOrEqual(at, 0.6 - 1e-9)
                XCTAssertLessThan(at, 0.62, "on the first frame after the time, not at the lift")
            }
        }
    }

    func testBothSidesOfTheTime() {
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(3, until: 0.55))), [])
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(3, until: 0.65))), [.trackpadHold(fingers: 3)])
        let short = holdRecognizer(3, Self.frames(Self.hand(3, until: 0.55)))
        guard case .holdTooShort(let held, let needed)? = short.miss else { return XCTFail("\(String(describing: short.miss))") }
        XCTAssertEqual(held, 0.55, accuracy: 0.011)
        XCTAssertEqual(needed, 0.6)
    }

    func testBothSidesOfTheLandingSpread() {
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(4, until: 1, spread: 0.14))), [.trackpadHold(fingers: 4)])
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(4, until: 1, spread: 0.17))), [])
        XCTAssertEqual(holdRecognizer(4, Self.frames(Self.hand(4, until: 1, spread: 0.17))).miss, .holdLandedApart(limit: 0.15))
        // All four there at once but never pressing, and gone quickly: not "landed apart".
        var light = Self.hand(4, until: 0.05)
        for i in light.indices { light[i].phase = { _ in .hovering } }
        XCTAssertEqual(holdRecognizer(4, Self.frames(light)).miss, .holdTooShort(held: 0, needed: 0.6))
        // Fingers gathering one by one, as a hand put down to rest does: no hold.
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(5, until: 2, spread: 0.6))), [])
    }

    func testBothSidesOfTheMovementInMillimetres() {
        let device = Self.magicTrackpad
        func drifting(_ mm: Double) -> [TouchFrame] {
            var fingers = Self.hand(3, until: 1)
            fingers[1].move = { t in (min(t, 0.4) / 0.4 * mm / 160, 0) }
            return Self.frames(fingers)
        }
        XCTAssertEqual(run(arbiter(Self.holds, device: device), drifting(2.5)), [.trackpadHold(fingers: 3)])
        XCTAssertEqual(run(arbiter(Self.holds, device: device), drifting(3.5)), [])
        XCTAssertEqual(holdRecognizer(3, device: device, drifting(3.5)).miss, .restMoved(limit: 3, inMillimetres: true))
        // Without a size, a fraction of the trackpad.
        func driftingFraction(_ f: Double) -> [TouchFrame] {
            var fingers = Self.hand(3, until: 1)
            fingers[0].move = { t in (0, min(t, 0.4) / 0.4 * f) }
            return Self.frames(fingers)
        }
        XCTAssertEqual(run(arbiter(Self.holds), driftingFraction(0.015)), [.trackpadHold(fingers: 3)])
        XCTAssertEqual(run(arbiter(Self.holds), driftingFraction(0.025)), [])
        XCTAssertEqual(holdRecognizer(3, driftingFraction(0.025)).miss, .restMoved(limit: 0.02, inMillimetres: false))
    }

    func testOnlyTheArmedCountsFireAndNeverOneOrSixFingers() {
        XCTAssertEqual(run(arbiter([.trackpadHold(fingers: 3)]), Self.frames(Self.hand(4, until: 1))), [])
        XCTAssertEqual(run(arbiter([.trackpadHold(fingers: 3)]), Self.frames(Self.hand(2, until: 1))), [])
        let odd = arbiter([.trackpadHold(fingers: 1), .trackpadHold(fingers: 6), .trackpadHold(fingers: 0)])
        XCTAssertTrue(odd.recognizers.isEmpty, "a file may say so; never armed")
        XCTAssertEqual(run(odd, Self.frames(Self.hand(1, until: 1))), [])
    }

    func testMoreFingersOrAFingerThatLiftsOrLandsEndsIt() {
        // A fifth finger joins a 4-finger hold before the time.
        var five = Self.hand(4, until: 1)
        five.append(Finger(id: 9, x: 0.8, down: 0.3, up: 1))
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(five)), [])
        XCTAssertEqual(holdRecognizer(4, Self.frames(five)).miss, .tooManyFingers(touched: 5))
        // One finger lifts before the time; the others rest on.
        var lifted = Self.hand(3, until: 1)
        lifted[2].up = 0.4
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(lifted)), [])
        guard case .holdTooShort(let held, _)? = holdRecognizer(3, Self.frames(lifted)).miss else { return XCTFail() }
        XCTAssertEqual(held, 0.4, accuracy: 0.011)
        // A finger lifts and another lands in its place, the count stays: still no hold.
        var swapped = Self.hand(3, until: 1)
        swapped[2].up = 0.3
        swapped.append(Finger(id: 7, x: 0.42, down: 0.3, up: 1))
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(swapped)), [])
    }

    /// When a touch ends, one finger often lifts a frame before the others: the reason is the same as all
    /// lifting at once.
    func testOneFingerLiftingFirstGivesTheSameReasonAsAllLifting() {
        let together = holdRecognizer(3, Self.frames(Self.hand(3, until: 0.4)))
        var first = Self.hand(3, until: 0.41)
        first[0].up = 0.4
        let apart = holdRecognizer(3, Self.frames(first))
        guard case .holdTooShort(let a, _)? = together.miss, case .holdTooShort(let b, _)? = apart.miss else {
            return XCTFail("\(String(describing: together.miss)) \(String(describing: apart.miss))")
        }
        XCTAssertEqual(a, b, accuracy: 0.011)
    }

    func testAFingerThatLetsGoEndsIt() {
        // The phase says a finger no longer presses (breaking, hovering): the hand is lifting.
        var frames = Self.frames(Self.hand(3, until: 1))
        for i in frames.indices where frames[i].timestamp >= 0.3 && !frames[i].touches.isEmpty {
            frames[i].touches[0].phase = .breaking
        }
        XCTAssertEqual(run(arbiter(Self.holds), frames), [])
        // Fingers that only hover over it at first have not landed yet: the time runs from when all press.
        var hovering = Self.frames(Self.hand(3, until: 1.3))
        for i in hovering.indices where hovering[i].timestamp < 0.1 && !hovering[i].touches.isEmpty {
            hovering[i].touches = hovering[i].touches.map { var t = $0; t.phase = .hovering; return t }
        }
        let fired = timed(arbiter(Self.holds), hovering)
        XCTAssertEqual(fired.map(\.1), [.trackpadHold(fingers: 3)])
        XCTAssertGreaterThanOrEqual(fired.first?.0 ?? 0, 0.7 - 1e-9)
    }

    func testAClickOrAPalmFailsIt() {
        // The mouse tap saw a click (ADR-0040).
        let frames = Self.frames(Self.hand(3, until: 1))
        let clicked = arbiter(Self.holds)
        var fired: [Trigger] = []
        for (i, frame) in frames.enumerated() {
            fired += clicked.process(frame)
            if i == 10 { clicked.noteClick() }
        }
        XCTAssertEqual(fired, [])
        // The frames say a button is down.
        var pressed = frames
        pressed[20].pressed = true
        XCTAssertEqual(run(arbiter(Self.holds), pressed), [])
        XCTAssertEqual(holdRecognizer(3, pressed).miss, .holdClicked)
        // A contact larger than a finger, where sizes are reported; a finger's size is fine.
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(3, until: 1, size: 2.6))), [])
        XCTAssertEqual(holdRecognizer(3, Self.frames(Self.hand(3, until: 1, size: 2.6))).miss, .holdTooLarge)
        XCTAssertEqual(run(arbiter(Self.holds), Self.frames(Self.hand(3, until: 1, size: 2.4))), [.trackpadHold(fingers: 3)])
    }

    func testNeverOnAMagicMouse() {
        let arbiter = self.arbiter(Self.holds.union([.trackpadTipTap(resting: 1, side: .left)]), device: Self.magicMouse)
        XCTAssertTrue(arbiter.recognizers.isEmpty)
        XCTAssertEqual(run(arbiter, Self.frames(Self.hand(3, until: 1))), [])
    }

    /// After a hold fired, nothing else of that touch fires: not the lift, not a tap, not a swipe.
    func testAfterAHoldTheLiftFiresNothing() {
        var fingers = Self.hand(3, until: 1.2)
        for i in fingers.indices { fingers[i].move = { t in (0, t > 0.8 ? (t - 0.8) * 0.8 : 0) } }
        let armed = Self.holds.union(TouchRecordingTests.broadTriggers(zonePrecision: .none))
        XCTAssertEqual(run(arbiter(armed), Self.frames(fingers)), [.trackpadHold(fingers: 3)])
    }

    // MARK: - The timer (rule 12)

    func testTheTimerIsAskedForOnceWhenAllFingersPress() {
        let arbiter = self.arbiter([.trackpadHold(fingers: 3)])
        let frames = Self.frames(Self.hand(3, until: 1, spread: 0.05))
        var holding: [(Double, Int, Double)] = []
        for frame in frames {
            for case .holding(let trigger, let token, let after) in arbiter.processEvents(frame) {
                XCTAssertEqual(trigger, .trackpadHold(fingers: 3))
                holding.append((frame.timestamp, token, after))
            }
        }
        XCTAssertEqual(holding.count, 1)
        XCTAssertEqual(holding.first?.0 ?? 0, 0.05, accuracy: 0.011, "when the last finger landed")
        XCTAssertEqual(holding.first?.2, 0.6)
        // No hold armed: never asked.
        let none = self.arbiter([.trackpadTap(fingers: 3)])
        XCTAssertFalse(frames.flatMap { none.processEvents($0) }.contains { if case .holding = $0 { return true }; return false })
    }

    /// Frames may stop while fingers rest perfectly still: the timer fires the hold, once.
    func testTheTimerFiresTheHoldWithoutFrames() {
        let arbiter = self.arbiter(Self.holds.union([.trackpadTap(fingers: 3)]))
        let frames = Self.frames(Self.hand(3, until: 0.1))
        var token: Int?
        for frame in frames.dropLast() {
            for case .holding(_, let t, _) in arbiter.processEvents(frame) { token = t }
        }
        let t = try! XCTUnwrap(token)
        XCTAssertEqual(arbiter.holdTimeUp(token: t + 1), [], "another token")
        XCTAssertEqual(arbiter.holdTimeUp(token: t), [.fired(.trackpadHold(fingers: 3))])
        XCTAssertEqual(arbiter.holdTimeUp(token: t), [], "once")
        XCTAssertEqual(arbiter.process(TouchFrame(timestamp: 1, touches: [])), [], "the lift fires nothing, not the tap")
    }

    /// Every way a rest ends before its timer runs out leaves the token finding nothing.
    func testEveryWayARestEndsDropsItsTimer() {
        let frames = Self.frames(Self.hand(3, until: 0.1))
        func resting() -> (GestureArbiter, Int) {
            let arbiter = self.arbiter(Self.holds)
            var token = 0
            for frame in frames.dropLast() {
                for case .holding(_, let t, _) in arbiter.processEvents(frame) { token = t }
            }
            return (arbiter, token)
        }
        let ends: [(String, (GestureArbiter) -> Void)] = [
            ("lift", { _ = $0.process(TouchFrame(timestamp: 0.2, touches: [])) }),
            ("reset", { $0.reset() }),
            ("reconfigured", { $0.configure(activeTriggers: Self.holds, settings: self.settings) }),
            ("pause or sleep", { $0.interruptRests() }),
            ("click", { $0.noteClick() }),
            ("finger moved", { a in
                _ = a.process(TouchFrame(timestamp: 0.1, touches: frames[5].touches.map { var t = $0; t.x += 0.1; return t }, pressed: false))
            }),
            ("finger landed", { a in
                _ = a.process(TouchFrame(timestamp: 0.1, touches: frames[5].touches + [TouchPoint(id: 9, x: 0.9, y: 0.2, phase: .touching)], pressed: false))
            }),
            ("button down", { a in
                _ = a.process(TouchFrame(timestamp: 0.1, touches: frames[5].touches, pressed: true))
            })
        ]
        for (name, end) in ends {
            let (arbiter, token) = resting()
            end(arbiter)
            XCTAssertEqual(arbiter.holdTimeUp(token: token), [], name)
            XCTAssertEqual(run(arbiter, [TouchFrame(timestamp: 1.5, touches: frames[5].touches, pressed: false),
                                         TouchFrame(timestamp: 1.6, touches: [])]), [], "\(name): nothing later either")
        }
    }

    /// Rule 5: a stale first frame starts the touch over, and the hold's time with it; the old timer finds
    /// nothing. A dropout while fingers rest is real time: the hold may fire then.
    func testAStaleFirstFrameStartsTheTimeOver() {
        let arbiter = self.arbiter(Self.holds)
        let touches = (1...3).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.06, y: 0.5, phase: .touching) }
        var tokens: [Int] = []
        var fired: [Trigger] = []
        func feed(_ frame: TouchFrame) {
            for event in arbiter.processEvents(frame) {
                if case .holding(_, let token, _) = event { tokens.append(token) }
                if let trigger = event.firedTrigger { fired.append(trigger) }
            }
        }
        feed(TouchFrame(timestamp: 0, touches: touches, pressed: false))
        feed(TouchFrame(timestamp: 120, touches: touches, pressed: false))
        feed(TouchFrame(timestamp: 120.2, touches: touches, pressed: false))
        XCTAssertEqual(fired, [], "minutes on the clock are no rest")
        XCTAssertEqual(tokens.count, 2, "a new timer from the frame the touch starts over at")
        XCTAssertEqual(arbiter.holdTimeUp(token: tokens[0]), [])
        feed(TouchFrame(timestamp: 120.3, touches: []))
        XCTAssertEqual(fired, [])
        XCTAssertEqual(arbiter.holdTimeUp(token: tokens[1]), [], "lifted")
    }

    func testTimeGoingBackwardsFiresNothing() {
        let arbiter = self.arbiter(Self.holds)
        let touches = (1...3).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.06, y: 0.5, phase: .touching) }
        var token = 0
        for frame in [TouchFrame(timestamp: 5, touches: touches, pressed: false), TouchFrame(timestamp: 4, touches: touches, pressed: false)] {
            for case .holding(_, let t, _) in arbiter.processEvents(frame) { token = t }
        }
        XCTAssertEqual(arbiter.process(TouchFrame(timestamp: 6, touches: touches, pressed: false)), [])
        XCTAssertEqual(arbiter.holdTimeUp(token: token), [])
    }

    func testTouchSessionsRouteTheTimerToItsDevice() {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: Self.holds, settings: settings)
        sessions.setDevices([TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115),
                             TouchDevice(id: 2, kind: .builtInTrackpad, width: 120, height: 75)])
        var token = 0
        for var frame in Self.frames(Self.hand(2, until: 0.1)).dropLast() {
            frame.device = 2
            for case .holding(_, let t, _) in sessions.processEvents(frame, shouldBegin: { _ in true }) { token = t }
        }
        XCTAssertEqual(sessions.holdTimeUp(device: 1, token: token), [], "another device")
        XCTAssertEqual(sessions.holdTimeUp(device: 2, token: token), [.fired(.trackpadHold(fingers: 2))])
        // Gone devices take their rests with them; `expireHold` fires the resting one, as the visualizer does.
        for var frame in Self.frames(Self.hand(2, until: 0.1)).dropLast() {
            frame.device = 1
            frame.timestamp += 10
            _ = sessions.processEvents(frame, shouldBegin: { _ in true })
        }
        sessions.interruptRests()
        XCTAssertEqual(sessions.expireHold(device: 1), [])
    }

    // MARK: - Holds and the other gestures

    func testTapsFireTheSameAndNotLater() {
        for n in 2...5 {
            let tap = Self.frames(Self.hand(n, until: 0.1))
            let with = timed(arbiter(Self.holds.union([.trackpadTap(fingers: n)])), tap)
            let without = timed(arbiter([.trackpadTap(fingers: n)]), tap)
            XCTAssertEqual(with.map(\.1), [.trackpadTap(fingers: n)])
            XCTAssertEqual(with.map(\.0), without.map(\.0), "at the same frame")
        }
        // Double taps too.
        var two = Self.hand(2, until: 0.08)
        two += Self.hand(2, until: 0.38).map { var f = $0; f.id += 10; f.down = 0.3; return f }
        let frames = Self.frames(two)
        let armed: Set<Trigger> = Self.holds.union([.trackpadDoubleTap(fingers: 2)])
        XCTAssertEqual(TouchRecording(expected: nil, frames: frames).replay(activeTriggers: armed, settings: settings),
                       [.trackpadDoubleTap(fingers: 2)])
    }

    /// A tap waiting for a second one, then a hand that rests: the tap fires first, then the hold.
    func testAWaitingTapFiresBeforeAHoldOfTheNextTouch() {
        var fingers = Self.hand(3, until: 0.08)
        fingers += Self.hand(3, until: 1.3).map { var f = $0; f.id += 10; f.down = 0.25; return f }
        let armed: Set<Trigger> = [.trackpadTap(fingers: 3), .trackpadDoubleTap(fingers: 3), .trackpadHold(fingers: 3)]
        XCTAssertEqual(run(arbiter(armed), Self.frames(fingers)), [.trackpadTap(fingers: 3), .trackpadHold(fingers: 3)])
    }

    func testSwipesPinchesAndRotationsFireTheSame() {
        for device in Self.devices {
            for n in 3...5 {
                // Moving at once.
                let swipe = RotateTests.hand(n, device: device, radius: 10) { RotateTests.Pose(drift: (0, 40 * $0)) }
                let swipes = Set(SwipeDirection.allCases.map { Trigger.trackpadSwipe(fingers: n, direction: $0) })
                XCTAssertEqual(run(arbiter(swipes.union(Self.holds), device: device), swipe), run(arbiter(swipes, device: device), swipe))
                XCTAssertEqual(run(arbiter(swipes.union(Self.holds), device: device), swipe).count, 1)
            }
            for n in 2...5 {
                let pinch = RotateTests.hand(n, device: device) { RotateTests.Pose(spread: 1 + 0.7 * $0) }
                let pinches = Set(PinchDirection.allCases.map { Trigger.trackpadPinch(fingers: n, direction: $0) })
                XCTAssertEqual(run(arbiter(pinches.union(Self.holds), device: device), pinch), [.trackpadPinch(fingers: n, direction: .outward)])
                let turn = RotateTests.turning(n, 60, device: device)
                let rotations = Set(RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: n, direction: $0) })
                XCTAssertEqual(run(arbiter(rotations.union(Self.holds), device: device), turn),
                               [.trackpadRotate(fingers: n, direction: .counterclockwise)])
            }
        }
    }

    /// A hand that rests a moment and then swipes: a swipe if it starts moving before the time is over, a hold
    /// if it rested the whole time (that is what a hold is).
    func testRestingBeforeASwipe() {
        func restThenSwipe(_ rest: Double) -> [TouchFrame] {
            var fingers = Self.hand(3, until: rest + 0.2)
            for i in fingers.indices { fingers[i].move = { t in (0, t > rest ? (t - rest) * 1.5 : 0) } }
            return Self.frames(fingers)
        }
        let armed = Self.holds.union(Set(SwipeDirection.allCases.map { Trigger.trackpadSwipe(fingers: 3, direction: $0) }))
        XCTAssertEqual(run(arbiter(armed), restThenSwipe(0.4)), [.trackpadSwipe(fingers: 3, direction: .up)])
        XCTAssertEqual(run(arbiter(armed), restThenSwipe(0.55)), [.trackpadSwipe(fingers: 3, direction: .up)])
        XCTAssertEqual(run(arbiter(armed), restThenSwipe(0.7)), [.trackpadHold(fingers: 3)])
    }

    func testEdgeSlidesAndEdgeSwipesFireTheSame() {
        let device = Self.magicTrackpad
        // One finger sliding along the left edge: holds have no one-finger count.
        let slide = Self.frames([Finger(id: 1, x: 0.02, y: 0.2, up: 0.5, move: { t in (0, t * 1.2) })])
        let slides: Set<Trigger> = [.trackpadEdgeSlide(edge: .left)]
        let s1 = TouchSessions(settings: settings)
        s1.configure(activeTriggers: slides.union(Self.holds), settings: settings)
        let s2 = TouchSessions(settings: settings)
        s2.configure(activeTriggers: slides, settings: settings)
        XCTAssertEqual(slide.flatMap { s1.processEvents($0, shouldBegin: { _ in true }).map { "\($0)" } },
                       slide.flatMap { s2.processEvents($0, shouldBegin: { _ in true }).map { "\($0)" } })
        // Two fingers swiping in from the left edge.
        let edgeSwipe = Self.frames([0, 1].map { i in
            Finger(id: i + 1, x: 0.02, y: 0.45 + Double(i) * 0.06, up: 0.25, move: { t in (t * 1.2, 0) })
        })
        let edges = Set(SwipeEdge.allCases.map { Trigger.trackpadEdgeSwipe(edge: $0) })
        XCTAssertEqual(run(arbiter(edges.union(Self.holds), device: device), edgeSwipe), run(arbiter(edges, device: device), edgeSwipe))
        XCTAssertEqual(run(arbiter(edges.union(Self.holds), device: device), edgeSwipe), [.trackpadEdgeSwipe(edge: .left)])
    }

    // MARK: - Real recordings

    private func fixtures() throws -> [(name: String, recording: TouchRecording)] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(files.count, 100)
        return try files.map { ($0.lastPathComponent, try TouchRecording.decode(String(contentsOf: $0, encoding: .utf8))) }
    }

    static let tipTaps = Set(TipTapSettings.restingCounts.flatMap { r in TipTapSide.allCases.map { Trigger.trackpadTipTap(resting: r, side: $0) } })

    /// ADR-0043's finding: two of the three resting hands put five contacts down within 30 ms and keep them
    /// still for seconds. To a 5-finger hold they are one; nothing tells them apart (no sizes in those
    /// recordings). The editor warns on every hold rule.
    static let restingHandsThatAreAFiveFingerHold: Set<String> = [
        "noise-rest-02.dexterity-touches.jsonl", "noise-rest-03.dexterity-touches.jsonl"
    ]

    /// Every real recording with every hold and tap beside resting fingers armed on top of everything else:
    /// exactly what it fires today, on its own device and as each size, also as if live. With only the new
    /// triggers armed, nothing fires but the two resting hands' 5-finger hold.
    func testFixturesFireTheSameWithEveryHoldAndTapBesideRestingFingersArmed() throws {
        let new = Self.holds.union(Self.tipTaps)
        let edges = Set(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) })
        var newer = Set(SwipeEdge.allCases.map { Trigger.trackpadEdgeSwipe(edge: $0) })
        for n in 3...5 { for d in SwipeDirection.diagonals { newer.insert(.trackpadSwipe(fingers: n, direction: d)) } }
        for n in 2...5 { for d in RotateDirection.allCases { newer.insert(.trackpadRotate(fingers: n, direction: d)) } }
        let pinches2 = Set(PinchDirection.allCases.map { Trigger.trackpadPinch(fingers: 2, direction: $0) })
        for (name, recording) in try fixtures() {
            let expected = recording.header.expected.map { [$0] } ?? []
            let finding = Self.restingHandsThatAreAFiveFingerHold.contains(name)
            // The real holds (#82) are what the new ones fire on their own, as the two resting hands' 5-finger hold.
            let ownHold = expected.filter { if case .trackpadHold = $0 { return true }; return false }
            let onlyNew: [Trigger] = finding ? [.trackpadHold(fingers: 5)] : ownHold
            let withNew = finding ? onlyNew : expected
            let precision: TapZone.Precision = recording.header.expected?.tapZone?.precision ?? .none
            let broad = TouchRecordingTests.broadTriggers(zonePrecision: precision, own: recording.header.expected).union(edges).union(pinches2).union(newer)
            XCTAssertEqual(recording.replay(activeTriggers: new.union(expected), settings: settings), finding ? onlyNew : expected,
                           "\(name), expected and the new ones")
            XCTAssertEqual(recording.replay(activeTriggers: broad, settings: settings), expected, "\(name), everything before")
            XCTAssertEqual(recording.replay(activeTriggers: broad.union(new), settings: settings), withNew, "\(name), everything armed")
            XCTAssertEqual(recording.replay(activeTriggers: new, settings: settings), onlyNew, "\(name), only the new ones")
            // Without the 5-finger hold, the resting hands fire nothing new either.
            XCTAssertEqual(recording.replay(activeTriggers: new.subtracting([.trackpadHold(fingers: 5)]), settings: settings),
                           ownHold.filter { $0 != .trackpadHold(fingers: 5) },
                           "\(name), the new ones but the 5-finger hold")
            for device in [Self.magicTrackpad, Self.builtIn]
            where !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                var tagged = recording
                tagged.header.devices = [device]
                tagged.frames = tagged.frames.map { var f = $0; f.device = 1; return f }
                XCTAssertEqual(tagged.replay(activeTriggers: broad.union(new), settings: settings), withNew,
                               "\(name) as a \(device.kind), everything armed")
                XCTAssertEqual(tagged.replay(activeTriggers: new, settings: settings), onlyNew, "\(name) as a \(device.kind), only the new ones")
            }
            // As if live: every finger touching, no button down, so taps beside resting fingers could fire.
            var live = recording
            live.frames = live.frames.map { frame in
                var f = frame
                f.touches = f.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t }
                if !f.touches.isEmpty { f.pressed = f.pressed ?? false }
                return f
            }
            XCTAssertEqual(live.replay(activeTriggers: broad.union(new), settings: settings), withNew, "\(name) as if live, everything armed")
            XCTAssertEqual(live.replay(activeTriggers: new, settings: settings), onlyNew, "\(name) as if live, only the new ones")
        }
    }

    /// The numbers ADR-0043 quotes, measured by the recognizer: how long the fingers of each real recording
    /// that land together within the landing spread rest still before they move, lift or another lands.
    func testHowLongTheRealFixturesRest() throws {
        var loose = settings
        loose.hold.duration = 10_000
        var longestDeliberate = 0.0
        for (name, recording) in try fixtures() where !name.hasPrefix("noise-rest") {
            // The real holds (#82) rest on purpose: this is about everything that must not be one.
            if case .trackpadHold? = recording.header.expected { continue }
            for n in 2...5 {
                var frames = recording.frames
                guard frames.contains(where: { $0.touches.count == n }) else { continue }
                // Rule 5: a stale first frame (`tap4-upper-01`) starts the touch over at the second.
                if frames.count > 1, frames[1].timestamp - frames[0].timestamp > GestureArbiter.staleFirstFrameGap {
                    frames.removeFirst()
                }
                for device in [Self.magicTrackpad, nil] {
                    let r = HoldRecognizer(fingers: n, device: device, settings: loose)
                    r.begin(at: frames[0])
                    var last = frames[0].timestamp
                    for frame in frames.dropFirst() where r.state == .possible {
                        if frame.touches.isEmpty { r.end(at: frame.timestamp) } else { r.update(with: frame) }
                        last = frame.timestamp
                    }
                    if let since = r.restingSince { longestDeliberate = max(longestDeliberate, last - since) }
                }
            }
        }
        // Taps, swipes, scrolls and pointing: the longest still rest is 0.195 s, a tap's.
        XCTAssertLessThan(longestDeliberate, 0.4, "a margin from the 0.6 s of a hold")
    }
}

/// Taps beside resting fingers (#57, ADR-0043).
final class TipTapTests: XCTestCase {
    private let settings = GestureSettings()
    private typealias Finger = RestTests.Finger
    private static let device = RestTests.magicTrackpad
    private static let all = RestTests.tipTaps

    /// `resting` fingers 0.08 apart (12.8 mm on a Magic Trackpad) from x 0.45, resting from 0 to 1 s; one more
    /// finger taps at (dx, dy) millimetres from the leftmost (dx < 0) or rightmost (dx > 0) resting finger,
    /// landing at `at` and lifting `duration` later.
    private func beside(_ resting: Int, dx: Double, dy: Double = 0, at: Double = 0.5, duration: Double = 0.1,
                        tapMove: Double = 0, restUntil: Double = 1) -> [Finger] {
        var fingers = (0..<resting).map { Finger(id: $0 + 1, x: 0.45 + Double($0) * 0.08, up: restUntil) }
        let anchor = dx < 0 ? fingers[0].x : fingers[resting - 1].x
        fingers.append(Finger(id: 9, x: anchor + dx / 160, y: 0.5 + dy / 115, down: at, up: at + duration,
                              move: { t in (tapMove / 160 * min(1, (t - at) / max(duration - 0.02, 0.01)), 0) }))
        return fingers
    }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = TipTapTests.device) -> GestureArbiter {
        let arbiter = GestureArbiter(settings: settings, device: device)
        arbiter.configure(activeTriggers: triggers, settings: settings)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [TouchFrame]) -> [Trigger] {
        frames.flatMap { arbiter.process($0) }
    }

    private func fire(_ fingers: [Finger], armed: Set<Trigger> = TipTapTests.all, live: Bool = true) -> [Trigger] {
        run(arbiter(armed), RestTests.frames(fingers, live: live))
    }

    private func miss(_ resting: Int, _ fingers: [Finger], sides: Set<TipTapSide> = Set(TipTapSide.allCases), live: Bool = true,
                      device: TouchDevice? = TipTapTests.device) -> GestureMiss? {
        let frames = RestTests.frames(fingers, live: live)
        let r = TipTapRecognizer(resting: resting, sides: sides, device: device, settings: settings)
        r.begin(at: frames[0])
        for frame in frames.dropFirst() where r.state == .possible {
            if frame.touches.isEmpty { r.end(at: frame.timestamp) } else { r.update(with: frame) }
        }
        return r.miss
    }

    func testLeftAndRightOfOneToThreeRestingFingers() {
        for resting in 1...3 {
            XCTAssertEqual(fire(beside(resting, dx: -15)), [.trackpadTipTap(resting: resting, side: .left)])
            XCTAssertEqual(fire(beside(resting, dx: 15)), [.trackpadTipTap(resting: resting, side: .right)])
        }
    }

    /// The resting fingers must press on the surface, as a hold's must (Gemini's review of #57). Both fingers
    /// lifting together: the resting one is already leaving on the frame the tapping one is gone from.
    func testARestingFingerThatIsLeavingIsNoRest() {
        var fingers = beside(1, dx: 15, at: 0.5, duration: 0.09, restUntil: 0.6)
        fingers[0].phase = { t in t < 0.575 ? .touching : .breaking }
        XCTAssertEqual(fire(fingers), [], "they lifted together")
        XCTAssertEqual(miss(1, fingers), .tipTapRestLifted)
    }

    /// A finger that only hovers has not rested: the rest counts from when it presses.
    func testAHoveringFingerHasNotRested() {
        var fingers = beside(1, dx: 15, at: 0.5)
        fingers[0].phase = { t in t < 0.445 ? .hovering : .touching }
        XCTAssertEqual(fire(fingers), [])
        guard case .tipTapNotRested(let rested, 0.3)? = miss(1, fingers) else { return XCTFail("\(String(describing: miss(1, fingers)))") }
        XCTAssertEqual(rested, 0.05, accuracy: 0.011)
    }

    /// The heel of the hand resting and an ordinary tap beside it is no tap beside a resting finger.
    func testARestingPalmIsNoRestingFinger() {
        var fingers = beside(1, dx: 15)
        fingers[0].size = 2.6
        XCTAssertEqual(fire(fingers), [])
        XCTAssertEqual(miss(1, fingers), .tapTooLarge)
        fingers[0].size = 2.5
        XCTAssertEqual(fire(fingers), [.trackpadTipTap(resting: 1, side: .right)], "a finger at the limit")
    }

    func testItFiresAtTheLiftWhileTheRestingFingersStayDown() {
        let frames = RestTests.frames(beside(2, dx: 15, at: 0.5, duration: 0.1))
        let arbiter = self.arbiter(Self.all)
        var at: Double?
        for frame in frames where !arbiter.process(frame).isEmpty { at = frame.timestamp }
        XCTAssertEqual(at ?? 0, 0.6, accuracy: 0.011)
    }

    func testBetweenTheRestingFingersIsNeither() {
        var fingers = beside(2, dx: 15)
        fingers[2].x = 0.49
        XCTAssertEqual(fire(fingers), [])
        XCTAssertEqual(miss(2, fingers), .tipTapBetween)
    }

    func testOnlyTheArmedSideAndCountFire() {
        XCTAssertEqual(fire(beside(1, dx: 15), armed: [.trackpadTipTap(resting: 1, side: .left)]), [])
        XCTAssertEqual(miss(1, beside(1, dx: 15), sides: [.left]), .otherDirection)
        XCTAssertEqual(fire(beside(2, dx: 15), armed: [.trackpadTipTap(resting: 1, side: .right)]), [])
        let odd = arbiter([.trackpadTipTap(resting: 0, side: .left), .trackpadTipTap(resting: 4, side: .left)])
        XCTAssertTrue(odd.recognizers.isEmpty, "a file may say so; never armed")
    }

    func testBothSidesOfTheRestBeforeTheTap() {
        XCTAssertEqual(fire(beside(1, dx: 15, at: 0.32)), [.trackpadTipTap(resting: 1, side: .right)])
        XCTAssertEqual(fire(beside(1, dx: 15, at: 0.28)), [])
        guard case .tipTapNotRested(let rested, 0.3)? = miss(1, beside(1, dx: 15, at: 0.28)) else { return XCTFail() }
        XCTAssertEqual(rested, 0.28, accuracy: 0.011)
    }

    func testBothSidesOfTheDistanceToTheSide() {
        XCTAssertEqual(fire(beside(1, dx: -9)), [.trackpadTipTap(resting: 1, side: .left)])
        XCTAssertEqual(fire(beside(1, dx: -7)), [])
        guard case .tipTapTooClose(let distance, 8, true)? = miss(1, beside(1, dx: -7)) else { return XCTFail() }
        XCTAssertEqual(distance, 7, accuracy: 1e-6)
        // Without a size, a fraction of the trackpad's width.
        let normalized = beside(1, dx: -0.04 * 160)
        XCTAssertEqual(run(arbiter(Self.all, device: nil), RestTests.frames(normalized)), [])
        guard case .tipTapTooClose(_, 0.05, false)? = miss(1, normalized, device: nil) else { return XCTFail() }
        XCTAssertEqual(run(arbiter(Self.all, device: nil), RestTests.frames(beside(1, dx: -0.06 * 160))),
                       [.trackpadTipTap(resting: 1, side: .left)])
    }

    func testBothSidesOfTheAngle() {
        XCTAssertEqual(fire(beside(1, dx: 15, dy: 15 * tan(40 * .pi / 180))), [.trackpadTipTap(resting: 1, side: .right)])
        XCTAssertEqual(fire(beside(1, dx: 15, dy: -15 * tan(40 * .pi / 180))), [.trackpadTipTap(resting: 1, side: .right)])
        XCTAssertEqual(fire(beside(1, dx: 15, dy: 15 * tan(50 * .pi / 180))), [])
        guard case .tipTapNotBeside(let angle, 45)? = miss(1, beside(1, dx: 15, dy: 15 * tan(50 * .pi / 180))) else { return XCTFail() }
        XCTAssertEqual(angle, 50, accuracy: 1e-6)
        // Straight above a resting finger: neither side.
        XCTAssertEqual(fire(beside(1, dx: 0.001, dy: 20)), [])
    }

    func testBothSidesOfTheTapsLength() {
        XCTAssertEqual(fire(beside(1, dx: 15, duration: 0.22)), [.trackpadTipTap(resting: 1, side: .right)])
        XCTAssertEqual(fire(beside(1, dx: 15, duration: 0.28)), [])
        XCTAssertEqual(miss(1, beside(1, dx: 15, duration: 0.28)), .tapTooLong(limit: 0.25))
    }

    func testBothSidesOfTheTapsMovement() {
        XCTAssertEqual(fire(beside(1, dx: 15, tapMove: 1.5)), [.trackpadTipTap(resting: 1, side: .right)])
        XCTAssertEqual(fire(beside(1, dx: 15, tapMove: 2.5)), [])
        XCTAssertEqual(miss(1, beside(1, dx: 15, tapMove: 2.5)), .tipTapFingerMoved(limit: 2, inMillimetres: true))
    }

    func testARestingFingerThatMovesDuringTheTapEndsIt() {
        var fingers = beside(1, dx: 15)
        fingers[0].move = { t in (t > 0.5 ? (t - 0.5) * 50 / 160 : 0, 0) }
        XCTAssertEqual(fire(fingers), [])
        XCTAssertEqual(miss(1, fingers), .restMoved(limit: 3, inMillimetres: true))
    }

    /// Pointing, then stopping: the finger rests from when it stopped. A finger still pointing is not resting.
    func testRestingStartsWhenTheFingerStops() {
        var stopped = beside(1, dx: 15, at: 0.75)
        stopped[0].move = { t in (min(t, 0.4) * 0.2, 0) }
        stopped[1].x += 0.4 * 0.2
        XCTAssertEqual(fire(stopped), [.trackpadTipTap(resting: 1, side: .right)], "rested 0.35 s")
        var pointing = beside(1, dx: 15, at: 0.5)
        pointing[0].move = { t in (min(t, 0.4) * 0.2, 0) }
        pointing[1].x += 0.4 * 0.2
        XCTAssertEqual(fire(pointing), [], "rested 0.1 s")
    }

    func testARestingFingerLiftingFirstOrWithTheTapEndsIt() {
        let first = beside(1, dx: 15, restUntil: 0.55)
        XCTAssertEqual(fire(first), [])
        XCTAssertEqual(miss(1, first), .tipTapRestLifted)
        let together = beside(1, dx: 15, restUntil: 0.6)
        XCTAssertEqual(fire(together), [])
        XCTAssertEqual(miss(1, together), .tipTapRestLifted, "the same reason")
    }

    func testAClickFailsIt() {
        let frames = RestTests.frames(beside(1, dx: 15))
        let arbiter = self.arbiter(Self.all)
        var fired: [Trigger] = []
        for (i, frame) in frames.enumerated() {
            fired += arbiter.process(frame)
            if i == 52 { arbiter.noteClick() }
        }
        XCTAssertEqual(fired, [])
        var pressed = frames
        pressed[55].pressed = true
        XCTAssertEqual(run(self.arbiter(Self.all), pressed), [])
    }

    /// Like a tap with one finger (ADR-0039): without the phases or the button state, nothing.
    func testWithoutPhasesOrTheButtonStateNothing() {
        XCTAssertEqual(fire(beside(1, dx: 15), live: false), [])
        XCTAssertEqual(miss(1, beside(1, dx: 15), live: false), .tipTapContactUnknown)
        var noButton = RestTests.frames(beside(1, dx: 15))
        for i in noButton.indices { noButton[i].pressed = nil }
        XCTAssertEqual(run(arbiter(Self.all), noButton), [])
        var hovering = RestTests.frames(beside(1, dx: 15))
        for i in hovering.indices {
            hovering[i].touches = hovering[i].touches.map { var t = $0; if t.id == 9 { t.phase = .hovering }; return t }
        }
        XCTAssertEqual(run(arbiter(Self.all), hovering), [], "a finger that never touched")
    }

    func testFiresOncePerTouch() {
        var fingers = beside(1, dx: 15, at: 0.4)
        fingers.append(Finger(id: 10, x: fingers[1].x, down: 0.7, up: 0.8))
        XCTAssertEqual(fire(fingers), [.trackpadTipTap(resting: 1, side: .right)])
    }

    // MARK: - Against the other gestures

    func testTwoFingerTapsScrollsAndPointingStayWhatTheyWere() {
        let armed = Self.all.union([.trackpadTap(fingers: 2), .trackpadTap(fingers: 1), .trackpadTap(fingers: 3)])
        // Two fingers tapping together.
        let tap2 = [Finger(id: 1, x: 0.4, up: 0.1), Finger(id: 2, x: 0.5, down: 0.01, up: 0.1)]
        XCTAssertEqual(fire(tap2, armed: armed), [.trackpadTap(fingers: 2)])
        guard case .tipTapNotRested(let rested, 0.3)? = miss(1, tap2) else { return XCTFail() }
        XCTAssertEqual(rested, 0.01, accuracy: 1e-6, "the second finger landed 10 ms after the first")
        // Three fingers tapping together.
        XCTAssertEqual(fire(RestTests.hand(3, until: 0.1), armed: armed), [.trackpadTap(fingers: 3)])
        // A two-finger scroll.
        let scroll = [0, 1].map { i in Finger(id: i + 1, x: 0.4 + Double(i) * 0.06, down: Double(i) * 0.02, up: 0.5, move: { t in (0, t * 0.5) }) }
        XCTAssertEqual(fire(scroll, armed: armed), [])
        // A second finger landing next to a pointing finger, and both scroll on.
        let late = [Finger(id: 1, x: 0.4, up: 1.2, move: { t in (0, t > 0.5 ? (t - 0.5) * 0.4 : 0) }),
                    Finger(id: 2, x: 0.5, down: 0.4, up: 1.2, move: { t in (0, t > 0.5 ? (t - 0.5) * 0.4 : 0) })]
        XCTAssertEqual(fire(late, armed: armed), [])
        // One finger pointing: a tap with one finger needs a short touch; resting is not one.
        XCTAssertEqual(fire([Finger(id: 1, x: 0.4, up: 1, move: { t in (t * 0.2, 0) })], armed: armed), [])
    }

    /// The tapping finger alone is not a one-finger tap while others rest.
    func testTheTappingFingerIsNoOneFingerTap() {
        XCTAssertEqual(fire(beside(1, dx: 15), armed: [.trackpadTap(fingers: 1)]), [])
        XCTAssertEqual(fire(beside(1, dx: 15), armed: [.trackpadTap(fingers: 1), .trackpadTap(fingers: 2)]), [])
    }

    /// A hold of the resting count and a tap beside: one of them, never both. The tapping finger landing ends
    /// the rest of a hold; a hold that fired first decided the touch.
    func testAHoldAndATapBesideAreNeverBoth() {
        let both: Set<Trigger> = [.trackpadHold(fingers: 2), .trackpadTipTap(resting: 2, side: .right),
                                  .trackpadHold(fingers: 3)]
        XCTAssertEqual(fire(beside(2, dx: 15, at: 0.4), armed: both), [.trackpadTipTap(resting: 2, side: .right)])
        XCTAssertEqual(fire(beside(2, dx: 15, at: 0.7), armed: both), [.trackpadHold(fingers: 2)])
    }

    func testTheCheckArmsThemOnlyForTheCountsARuleHas() {
        XCTAssertFalse(TouchDiagnostics.checkedTriggers.contains { $0.isTipTap || $0.isHold })
        let with = TouchDiagnostics.checkedTriggers(for: [.trackpadTipTap(resting: 2, side: .left), .trackpadHold(fingers: 4)])
        // Only the side the rule has: armed on the other side too, the check would take a tap the real session
        // lets go (`otherDirection`) and miss what follows it in the same touch.
        XCTAssertEqual(Set(with.filter(\.isTipTap)), [.trackpadTipTap(resting: 2, side: .left)])
        XCTAssertEqual(Set(with.filter(\.isHold)), [.trackpadHold(fingers: 4)])
    }
}

/// The rule editor, the rules file, approvals and macOS for holds and taps beside resting fingers (#57).
final class RestEditorTests: XCTestCase {
    func testTheListOffersHoldsAndTapsBesideRestingFingers() {
        let listed = TriggerCatalog.listedTrackpadTriggers
        for n in 2...5 { XCTAssertTrue(listed.contains(.trackpadHold(fingers: n))) }
        XCTAssertFalse(listed.contains(.trackpadHold(fingers: 1)))
        XCTAssertFalse(listed.contains(.trackpadHold(fingers: 6)))
        for resting in 1...3 {
            for side in TipTapSide.allCases { XCTAssertTrue(listed.contains(.trackpadTipTap(resting: resting, side: side))) }
        }
        XCTAssertFalse(listed.contains(.trackpadTipTap(resting: 4, side: .left)))
        XCTAssertEqual(TriggerCatalog.group(of: .trackpadHold(fingers: 3)), .hold)
        XCTAssertEqual(TriggerCatalog.group(of: .trackpadTipTap(resting: 1, side: .left)), .tap)
        XCTAssertEqual(TriggerCatalog.Group.hold.title, "Hold")
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadHold(fingers: 2)), "hand.raised")
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadTipTap(resting: 1, side: .left)), "hand.point.left")
        XCTAssertEqual(TriggerCatalog.symbol(for: .trackpadTipTap(resting: 1, side: .right)), "hand.point.right")
        XCTAssertEqual(Set(TriggerCatalog.search("hold").map(\.trigger)), Set((2...5).map { Trigger.trackpadHold(fingers: $0) }))
        XCTAssertEqual(TriggerCatalog.search("4 hold").map(\.trigger), [.trackpadHold(fingers: 4)])
        XCTAssertEqual(Set(TriggerCatalog.search("tiptap").map(\.trigger)), RestTests.tipTaps)
        XCTAssertEqual(TriggerCatalog.search("tiptap 2 left").map(\.trigger), [.trackpadTipTap(resting: 2, side: .left)])
        XCTAssertEqual(Set(TriggerCatalog.search("resting right").map(\.trigger)),
                       Set((1...3).map { Trigger.trackpadTipTap(resting: $0, side: .right) }))
        let groups = TriggerCatalog.entries.map(\.group)
        XCTAssertLessThan(groups.firstIndex(of: .rotate)!, groups.firstIndex(of: .hold)!)
        XCTAssertLessThan(groups.firstIndex(of: .hold)!, groups.firstIndex(of: .edge)!)
        XCTAssertEqual(Loc.$override.withValue("de") { TriggerCatalog.search("halten 3").map(\.trigger) }, [.trackpadHold(fingers: 3)])
    }

    /// Recording takes a tap beside resting fingers, never a hold: a hand resting while the user gets ready
    /// would record one.
    func testRecordingTakesTapsBesideRestingFingersButNoHold() {
        XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains { $0.isHold })
        XCTAssertEqual(TriggerRecording.recordableTrackpadTriggers.filter(\.isTipTap), RestTests.tipTaps)
    }

    func testTitlesAreWholeTexts() {
        XCTAssertEqual(Trigger.trackpadHold(fingers: 3).title, "3-finger hold")
        XCTAssertEqual(Trigger.trackpadTipTap(resting: 1, side: .left).title, "Tap to the left of 1 resting finger")
        XCTAssertEqual(Trigger.trackpadTipTap(resting: 2, side: .right).title, "Tap to the right of 2 resting fingers")
        XCTAssertEqual(Loc.$override.withValue("de") { Trigger.trackpadHold(fingers: 2).title }, "Halten mit 2 Fingern")
        XCTAssertEqual(Loc.$override.withValue("de") { Trigger.trackpadTipTap(resting: 1, side: .right).title },
                       "Tippen rechts neben 1 ruhendem Finger")
        XCTAssertEqual(Loc.$override.withValue("ru") { Trigger.trackpadTipTap(resting: 3, side: .left).title },
                       "Касание слева от 3 неподвижных пальцев")
        XCTAssertEqual(Loc.$override.withValue("uk") { Trigger.trackpadHold(fingers: 5).title }, "Утримання 5 пальцями")
        XCTAssertEqual(GestureKind.tipTap(resting: 2).title, "Tap beside 2 resting fingers")
        XCTAssertEqual(GestureKind.tipTap(resting: 2).fingers, 3, "made with one finger more")
        XCTAssertEqual(GestureKind.hold(fingers: 4).title, "4-finger hold")
        XCTAssertEqual(GestureKind(.trackpadTipTap(resting: 1, side: .left)), .tipTap(resting: 1))
        XCTAssertEqual(GestureKind(.trackpadHold(fingers: 4)), .hold(fingers: 4))
    }

    func testJSONAndOldFilesAreUnchanged() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadHold(fingers: 3)), as: UTF8.self), #"{"trackpadHold":{"fingers":3}}"#)
        XCTAssertEqual(String(decoding: try encoder.encode(Trigger.trackpadTipTap(resting: 1, side: .right)), as: UTF8.self),
                       #"{"trackpadTipTap":{"resting":1,"side":"right"}}"#)
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadHold":{"fingers":2}}"#.utf8)), .trackpadHold(fingers: 2))
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadTipTap":{"side":"left","resting":2}}"#.utf8)),
                       .trackpadTipTap(resting: 2, side: .left))
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadTipTap":{"resting":2,"side":"middle"}}"#.utf8)))
        XCTAssertEqual(ConfigSchema.currentVersion, 1, "no schema change: only new values")
        // The settings are not written to config.json; an old file reads with the defaults.
        let old = try JSONDecoder().decode(GestureSettings.self, from: Data(#"{"tapMaxDuration":0.25}"#.utf8))
        XCTAssertEqual(old.hold, HoldSettings())
        XCTAssertEqual(old.tipTap, TipTapSettings())
        XCTAssertFalse(String(decoding: try encoder.encode(GestureSettings()), as: UTF8.self).contains("hold"))
    }

    /// The canonical encoding v1 is pinned (ADR-0034): old rules encode as before; the new triggers encode to
    /// atoms no older rule had.
    func testFingerprintsOfOldTriggersAreUnchanged() {
        let old = Rule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Zoom",
                       trigger: .trackpadTap(fingers: 3), actions: [.minimizeFrontWindow])
        let oldEncoding = String(decoding: RuleFingerprint.canonicalEncoding(of: old), as: UTF8.self)
        var hold = old
        hold.trigger = .trackpadHold(fingers: 3)
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: hold), as: UTF8.self).contains("12:trackpadHold1:3"))
        var left = old
        left.trigger = .trackpadTipTap(resting: 1, side: .left)
        XCTAssertTrue(String(decoding: RuleFingerprint.canonicalEncoding(of: left), as: UTF8.self).contains("14:trackpadTipTap1:14:left"))
        var right = left
        right.trigger = .trackpadTipTap(resting: 1, side: .right)
        var two = left
        two.trigger = .trackpadTipTap(resting: 2, side: .left)
        XCTAssertEqual(Set([old, hold, left, right, two].map(\.fingerprint)).count, 5)
        XCTAssertEqual(String(decoding: RuleFingerprint.canonicalEncoding(of: old), as: UTF8.self), oldEncoding)
    }

    func testTheEditorWarnsOnEveryEnabledHoldRule() {
        let action = [DraftAction(action: .system(command: .missionControl))]
        let hold = RuleDraft(name: "r", trigger: .trackpadHold(fingers: 5), actions: action)
        XCTAssertEqual(RuleWarnings.check(hold, against: []), [.holdRunsOnRestingHand(seconds: 0.6)])
        XCTAssertEqual(RuleWarning.holdRunsOnRestingHand(seconds: 0.6).message,
                       "This rule runs whenever that many fingers land together and stay still for 0.6 s, also when you only rest your hand on the trackpad.")
        var off = hold
        off.enabled = false
        XCTAssertEqual(RuleWarnings.check(off, against: []), [])
        XCTAssertEqual(RuleWarnings.check(RuleDraft(name: "r", trigger: .trackpadTipTap(resting: 1, side: .left), actions: action), against: []), [])
    }
}

/// The touch visualizer and holds and taps beside resting fingers (#57).
final class RestDiagnosticsTests: XCTestCase {
    private let settings = GestureSettings()

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for frame in frames { last = diagnostics.observe(frame, real: .none) }
        return last
    }

    /// A rule for the right side only, a tap on the left: the real session lets it go, and so does the check.
    func testATapOnTheSideWithoutARuleIsNoTipTapInTheCheckEither() {
        let fingers = [RestTests.Finger(id: 1, x: 0.6, up: 1), RestTests.Finger(id: 9, x: 0.4, down: 0.5, up: 0.6)]
        let frames = RestTests.frames(fingers)
        let real: Set<Trigger> = [.trackpadTipTap(resting: 1, side: .right)]
        XCTAssertEqual(TouchRecording(expected: nil, frames: frames).replay(activeTriggers: real, settings: settings), [], "the real session")
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: real, settings: settings)
        guard case .nothing(_, let misses)? = run(diagnostics, frames)?.latest?.verdict else {
            return XCTFail("\(String(describing: run(diagnostics, frames)?.latest))")
        }
        let tipTap = misses.first { $0.kind == .tipTap(resting: 1) }
        XCTAssertEqual(tipTap?.miss, .otherDirection)
    }

    /// Without a hold or tap-beside rule the check arms neither, so it explains taps and resting hands exactly
    /// as the real session decides them: nothing about holds.
    func testWithoutSuchRulesTheCheckExplainsTapsAndRestingHandsAsBefore() throws {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadTap(fingers: 3), .trackpadSwipe(fingers: 3, direction: .up)], settings: settings)
        guard case .unarmed(let tap, nil)? = run(diagnostics, RestTests.frames(RestTests.hand(3, until: 0.1)))?.latest?.verdict else {
            return XCTFail("a tap")
        }
        XCTAssertEqual(tap.withTapZone(nil), .trackpadTap(fingers: 3), "with the quarter it landed in")
        let rest = run(diagnostics, RestTests.frames(RestTests.hand(3, until: 1.5)))
        guard case .nothing(3, let misses)? = rest?.latest?.verdict else { return XCTFail("\(String(describing: rest?.latest))") }
        XCTAssertFalse(misses.contains { if case .hold = $0.kind { return true }; if case .tipTap = $0.kind { return true }; return false })
        XCTAssertEqual(misses.first?.kind, .tap(fingers: 3))
        // The real resting hands too: what the check says is what it said before (no hold, no tap beside).
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        for name in ["noise-rest-02", "noise-rest-03"] {
            let recording = try TouchRecording.decode(String(contentsOf: dir.appendingPathComponent("\(name).dexterity-touches.jsonl"), encoding: .utf8))
            let check = TouchDiagnostics(settings: settings)
            check.configure(realTriggers: TouchRecordingTests.broadTriggers(zonePrecision: .none), settings: settings)
            guard case .nothing(_, let misses)? = run(check, recording.frames + [TouchFrame(timestamp: 1e6, touches: [])])?.latest?.verdict else {
                return XCTFail(name)
            }
            XCTAssertFalse(misses.contains { if case .hold = $0.kind { return true }; return false }, name)
        }
    }

    func testAHoldTooShortSaysHowLong() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadHold(fingers: 3)], settings: settings)
        let update = run(diagnostics, RestTests.frames(RestTests.hand(3, until: 0.4)))
        guard case .nothing(3, let misses)? = update?.latest?.verdict else { return XCTFail("\(String(describing: update?.latest))") }
        XCTAssertEqual(misses.first?.kind, .hold(fingers: 3))
        guard case .holdTooShort(let held, 0.6)? = misses.first?.miss else { return XCTFail("\(misses)") }
        XCTAssertEqual(held, 0.4, accuracy: 0.011)
    }

    /// The real session's timer fired the hold between frames: the verdict shows it, with the resting fingers,
    /// and the lift adds nothing.
    func testAHoldFiredByTheTimerIsShown() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadHold(fingers: 3)], settings: settings)
        let frames = RestTests.frames(RestTests.hand(3, until: 0.1))
        for frame in frames.dropLast() { _ = diagnostics.observe(frame, real: .none) }
        let update = diagnostics.holdFired(.trackpadHold(fingers: 3), outcome: .noRule, device: nil)
        XCTAssertEqual(update.latest?.verdict, .unarmed(.trackpadHold(fingers: 3), nil))
        XCTAssertEqual(update.frame.touches.count, 3, "the resting fingers stay drawn")
        XCTAssertTrue(update.touching)
        let lifted = diagnostics.observe(frames.last!, real: .none)
        XCTAssertEqual(lifted.latest?.verdict, .unarmed(.trackpadHold(fingers: 3), nil))
        XCTAssertEqual(lifted.latest?.session, update.latest?.session)
    }

    /// Paused or asleep while the fingers rested: the check drops its hold as the real session does.
    func testAnInterruptedRestIsExplained() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadHold(fingers: 3)], settings: settings)
        let frames = RestTests.frames(RestTests.hand(3, until: 1))
        for frame in frames.prefix(10) { _ = diagnostics.observe(frame, real: .none) }
        diagnostics.interruptRests()
        var last: TouchVisualizerUpdate?
        for frame in frames.dropFirst(10) { last = diagnostics.observe(frame, real: .none) }
        guard case .nothing(3, let misses)? = last?.latest?.verdict else { return XCTFail("\(String(describing: last?.latest))") }
        XCTAssertEqual(misses.first?.miss, .restInterrupted)
    }

    func testATapBetweenRestingFingersSaysSo() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadTipTap(resting: 2, side: .left)], settings: settings)
        let fingers = [RestTests.Finger(id: 1, x: 0.4, up: 1), RestTests.Finger(id: 2, x: 0.6, up: 1),
                       RestTests.Finger(id: 3, x: 0.5, down: 0.5, up: 0.6)]
        let update = run(diagnostics, RestTests.frames(fingers))
        guard case .nothing(3, let misses)? = update?.latest?.verdict else { return XCTFail("\(String(describing: update?.latest))") }
        XCTAssertEqual(misses.first, RecognizerMiss(kind: .tipTap(resting: 2), miss: .tipTapBetween))
    }

    func testMessages() {
        XCTAssertEqual(GestureMiss.holdLandedApart(limit: 0.15).message,
                       "The fingers landed more than 0.15 s apart; a hold begins with all fingers landing together.")
        XCTAssertEqual(GestureMiss.restMoved(limit: 3, inMillimetres: true).message,
                       "A resting finger moved more than 3.0 mm; resting fingers must stay still.")
        XCTAssertEqual(GestureMiss.restMoved(limit: 0.02, inMillimetres: false).message,
                       "A resting finger moved more than 2% of the trackpad; resting fingers must stay still.")
        XCTAssertEqual(GestureMiss.holdTooShort(held: 0.42, needed: 0.6).message, "The fingers rested 0.42 s; a hold needs 0.60 s.")
        XCTAssertEqual(GestureMiss.holdClicked.message, "The trackpad was clicked, so it was not a hold.")
        XCTAssertEqual(GestureMiss.tipTapBetween.message, "The finger tapped between the resting fingers, not to their left or right.")
        XCTAssertEqual(GestureMiss.tipTapNotBeside(angle: 52, limit: 45).message,
                       "The finger tapped 52° above or below the resting fingers; a tap beside them may be at most 45° off level.")
        XCTAssertEqual(GestureMiss.tipTapTooClose(distance: 6.6, needed: 8, inMillimetres: true).message,
                       "The finger tapped 7 mm to the side of the resting fingers; a tap beside them needs at least 8 mm.")
        XCTAssertEqual(GestureMiss.tipTapNotRested(rested: 0.12, needed: 0.3).message,
                       "The other fingers had rested 0.12 s when this finger landed; a tap beside resting fingers needs 0.30 s of rest first.")
        XCTAssertEqual(Loc.$override.withValue("fr") { GestureMiss.holdClicked.message }, "Le trackpad a été cliqué : ce n’était donc pas un maintien.")
        XCTAssertEqual(Loc.$override.withValue("pl") { GestureMiss.tipTapRestLifted.message },
                       "Nieruchomy palec uniósł się przed palcem, który stukał.")
    }
}
