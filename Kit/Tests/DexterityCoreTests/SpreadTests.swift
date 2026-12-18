import XCTest
@testable import DexterityCore

/// Spreads with 2-5 fingers (#91, ADR-0044): the recognizer on `PinchMeasure`, its place in the arbiter, the format,
/// the Rules window and the real pinches replayed with spreads armed.
final class SpreadTests: XCTestCase {
    private let settings = GestureSettings()
    private static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private static let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
    private static let mouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 70)
    private static let devices: [TouchDevice?] = [nil, magicTrackpad, builtIn]

    private func spread(_ fingers: Int) -> Trigger { .trackpadSpread(fingers: fingers) }
    private func pinch(_ fingers: Int, _ direction: PinchDirection) -> Trigger { .trackpadPinch(fingers: fingers, direction: direction) }
    private func pinches(_ fingers: Int) -> Set<Trigger> { Set(PinchDirection.allCases.map { pinch(fingers, $0) }) }
    private var everyPinch: Set<Trigger> { Set((2...5).flatMap { pinches($0) }) }
    private var everySpread: Set<Trigger> { Set((2...5).map { spread($0) }) }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil) -> GestureArbiter {
        let arbiter = GestureArbiter(settings: settings, device: device)
        arbiter.configure(activeTriggers: triggers, settings: settings)
        return arbiter
    }

    private func events(_ arbiter: GestureArbiter, _ frames: [TouchFrame], accept: Bool = true) -> [(index: Int, event: GestureEvent)] {
        var list: [(Int, GestureEvent)] = []
        for (index, frame) in frames.enumerated() {
            for event in arbiter.processEvents(frame, shouldBegin: { _ in accept }) { list.append((index, event)) }
        }
        return list
    }

    private func firstFired(_ list: [(index: Int, event: GestureEvent)]) -> (index: Int, trigger: Trigger)? {
        for (index, event) in list { if case .fired(let t) = event { return (index, t) } }
        return nil
    }

    private func firstBegan(_ list: [(index: Int, event: GestureEvent)]) -> (index: Int, trigger: Trigger)? {
        for (index, event) in list { if case .began(let t) = event { return (index, t) } }
        return nil
    }

    private func progresses(_ list: [(index: Int, event: GestureEvent)]) -> [Double] {
        list.compactMap { if case .changed(_, let p) = $0.event { return p } else { return nil } }
    }

    private func ended(_ list: [(index: Int, event: GestureEvent)]) -> [GestureEndReason] {
        list.compactMap { if case .ended(_, let reason) = $0.event { return reason } else { return nil } }
    }

    /// The fingers' spread, as a factor of what it was when they landed, one factor per frame, then the lift.
    private func spreading(_ fingers: Int, _ factors: [Double], device: TouchDevice?) -> [TouchFrame] {
        let steps = factors.count - 1
        return RotateTests.hand(fingers, device: device, steps: steps) { f in
            RotateTests.Pose(spread: factors[Int((f * Double(steps)).rounded())])
        }
    }

    /// Evenly from 1 to `end` over 20 frames.
    private func spreading(_ fingers: Int, to end: Double, device: TouchDevice?) -> [TouchFrame] {
        RotateTests.hand(fingers, device: device) { RotateTests.Pose(spread: 1 + (end - 1) * $0) }
    }

    // MARK: - Begins where the pinch is recognized

    /// The spread begins on the very frame its pinch fires, for every count, in and out, on every device; a spread
    /// that begins takes the pinch (it never fires); refused, the pinch fires on that same frame.
    func testBeginsOnTheFrameItsPinchIsRecognized() {
        for device in Self.devices {
            for n in 2...5 {
                for end in [3.0, 0.2] {
                    let frames = spreading(n, to: end, device: device)
                    let label = "\(n) fingers, \(end > 1 ? "apart" : "together"), \(String(describing: device?.kind))"
                    let fired = firstFired(events(arbiter(pinches(n), device: device), frames))
                    XCTAssertNotNil(fired, label)
                    for armed in [[spread(n)], [spread(n)] + Array(pinches(n)), Array(everySpread) + Array(everyPinch)] as [[Trigger]] {
                        let accepted = events(arbiter(Set(armed), device: device), frames)
                        XCTAssertEqual(firstBegan(accepted)?.trigger, spread(n), label)
                        XCTAssertEqual(firstBegan(accepted)?.index, fired?.index, "\(label): on the frame its pinch fires")
                        XCTAssertNil(firstFired(accepted), "\(label): a spread that began takes its pinch")
                        XCTAssertEqual(ended(accepted), [.lifted], label)
                        if armed.contains(pinch(n, .inward)) {
                            let refused = events(arbiter(Set(armed), device: device), frames, accept: false)
                            XCTAssertNil(firstBegan(refused), label)
                            XCTAssertEqual(firstFired(refused)?.index, fired?.index, "\(label): refused, the pinch fires on the same frame")
                            XCTAssertEqual(firstFired(refused)?.trigger, fired?.trigger, label)
                        }
                    }
                    // Apart is more.
                    let last = progresses(events(arbiter([spread(n)], device: device), frames)).last ?? 0
                    XCTAssertEqual(last > 0, end > 1, "\(label): apart is positive")
                }
            }
        }
    }

    /// A spread too small, one that travels as a swipe does, fingers of another count: no spread, as no pinch.
    func testWhatIsNoPinchIsNoSpread() {
        for device in Self.devices {
            XCTAssertNil(firstBegan(events(arbiter([spread(3)], device: device), spreading(3, to: 1.2, device: device))), "too small")
            let travelling = RotateTests.hand(3, device: device) { f in
                RotateTests.Pose(spread: 1 + 2 * f, drift: (x: 400 * f, y: 0))
            }
            XCTAssertNil(firstBegan(events(arbiter([spread(3)], device: device), travelling)), "the centre moved")
            XCTAssertNil(firstBegan(events(arbiter([spread(4)], device: device), spreading(3, to: 3, device: device))), "another count")
            XCTAssertNil(firstBegan(events(arbiter([spread(3)], device: device), spreading(4, to: 3, device: device))), "more fingers")
        }
    }

    func testArmedForTwoToFiveFingersAndNeverOnAMagicMouse() {
        XCTAssertTrue(arbiter(Set([spread(1), spread(6), spread(0)])).recognizers.isEmpty, "2-5 fingers only, whatever a file says")
        let a = arbiter(everySpread, device: Self.mouse)
        XCTAssertTrue(a.recognizers.isEmpty)
        XCTAssertNil(firstBegan(events(a, spreading(2, to: 3, device: Self.mouse))))
    }

    func testPriorityIsBeforeThePinch() {
        let a = arbiter(pinches(3).union([spread(3), .trackpadTurn(fingers: 3)]))
        XCTAssertEqual(a.recognizers.map(\.id), ["spread.3", "pinch.3", "turn.3"])
        XCTAssertEqual(SpreadRecognizer(fingers: 3, settings: settings).priority, 9)
    }

    /// The pinch's own recognizer is the one it was: the measure is shared, nothing else changed. Every threshold
    /// of its decision, on both sides.
    func testThePinchStillDecidesAsBefore() {
        let limit = settings.pinchMinRatioChange
        for end in [1 + limit - 0.02, 1 + limit + 0.02, 1 - limit + 0.02, 1 - limit - 0.02] {
            let recognizer = PinchRecognizer(fingers: 3, directions: Set(PinchDirection.allCases), settings: settings)
            let frames = RotateTests.hand(3, device: nil, steps: 1) { RotateTests.Pose(spread: 1 + (end - 1) * $0) }
            recognizer.begin(at: frames[0])
            recognizer.update(with: frames[1])
            let expected = abs(end - 1) >= limit
            if expected {
                XCTAssertEqual(recognizer.state, .recognized(pinch(3, end > 1 ? .outward : .inward)), "\(end)")
            } else {
                XCTAssertEqual(recognizer.state, .possible, "\(end)")
            }
        }
    }

    // MARK: - After the start

    /// A doubling of the spread from the start is the full range: 1 = 100 %. In frames of exact factors: the spread
    /// begins at 1.4 (the pinch's 35 % passed), and counts from there.
    func testProgressIsTheLogarithmOfTheRatioInDoublings() {
        for device in Self.devices {
            for n in 2...5 {
                let frames = spreading(n, [1, 1, 1.4, 2.8, 5.6, 2.8, 1.4, 0.7, 0.35], device: device)
                let list = events(arbiter([spread(n)], device: device), frames)
                XCTAssertEqual(firstBegan(list)?.index, 2, "\(n)")
                let values = progresses(list)
                let expected: [Double] = [1, 2, 1, 0, -1, -2]
                XCTAssertEqual(values.count, expected.count, "\(n)")
                for (value, wanted) in zip(values, expected) {
                    XCTAssertEqual(value, wanted, accuracy: 1e-6, "\(n) fingers, \(String(describing: device?.kind))")
                }
                XCTAssertEqual(ended(list), [.lifted])
            }
        }
        XCTAssertEqual(settings.continuous.spreadFullRangeRatio, 2)
    }

    /// After the start the centre may travel and the fingers may turn: only the spread counts.
    func testTheCentresTravelAndTheTurnAreIgnoredAfterTheStart() {
        for device in Self.devices {
            let still = spreading(3, [1, 1, 1.4, 2.8, 2.8, 2.8, 2.8], device: device)
            let moving = RotateTests.hand(3, device: device, steps: 6) { f in
                let step = Int((f * 6).rounded())
                let factors: [Double] = [1, 1, 1.4, 2.8, 2.8, 2.8, 2.8]
                return RotateTests.Pose(degrees: step >= 3 ? 90 * Double(step - 2) : 0, spread: factors[step],
                                        drift: (x: step >= 3 ? 40 * Double(step - 2) : 0, y: step >= 3 ? -25 * Double(step - 2) : 0))
            }
            let a = events(arbiter([spread(3)], device: device), still)
            let b = events(arbiter([spread(3)], device: device), moving)
            XCTAssertEqual(ended(b), [.lifted], "never ended on the way")
            let expected = progresses(a)
            let got = progresses(b)
            XCTAssertEqual(got.count, expected.count)
            for (x, y) in zip(got, expected) { XCTAssertEqual(x, y, accuracy: 1e-6) }
        }
    }

    /// Fingers that gather at one point for a moment (the spread is zero) or give a number that is none add nothing:
    /// no jump, no NaN, and the progress goes on from where it was.
    func testASpreadAtZeroOrNotANumberAddsNothing() {
        let device = Self.magicTrackpad
        let factors: [Double] = [1, 1, 1.4, 2.8, 0, 0.00001, 5.6]
        let list = events(arbiter([spread(3)], device: device), spreading(3, factors, device: device))
        let values = progresses(list)
        XCTAssertEqual(values.count, 4)
        XCTAssertEqual(values[0], 1, accuracy: 1e-6)
        XCTAssertEqual(values[1], 1, accuracy: 1e-6, "all fingers at one point: nothing added")
        XCTAssertEqual(values[2], 1, accuracy: 1e-6, "a hair's breadth: nothing added")
        XCTAssertEqual(values[3], 2, accuracy: 1e-6, "and on")
        XCTAssertTrue(values.allSatisfy { $0.isFinite })
        XCTAssertEqual(ended(list), [.lifted])

        var frames = spreading(3, [1, 1, 1.4, 2.8, 2.8], device: device)
        frames[4].touches[0] = TouchPoint(id: frames[4].touches[0].id, x: .nan, y: 0.5)
        let broken = progresses(events(arbiter([spread(3)], device: device), frames))
        XCTAssertEqual(broken.count, 2)
        XCTAssertTrue(broken.allSatisfy { $0.isFinite })
        XCTAssertEqual(broken.last ?? .nan, 1, accuracy: 1e-6, "a frame that is no number adds nothing")
        // A spread that began at once cannot begin from nothing: fingers that land together never begin one.
        XCTAssertNil(firstBegan(events(arbiter([spread(3)], device: device), spreading(3, [0, 0, 0, 0, 1], device: device))))
    }

    // MARK: - Every way it ends, and why

    private func under(_ fingers: Int = 3, device: TouchDevice? = SpreadTests.magicTrackpad) -> (GestureArbiter, [TouchFrame]) {
        let a = arbiter([spread(fingers)], device: device)
        var frames = spreading(fingers, [1, 1, 1.4, 2.0, 2.4], device: device)
        frames.removeLast()
        _ = events(a, frames)
        XCTAssertTrue(a.isContinuing)
        return (a, frames)
    }

    func testTheLastFingersLeavingEndsItLifted() {
        let (a, _) = under()
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: [])), [.ended(spread(3), reason: .lifted)])
        XCTAssertFalse(a.isContinuing)
    }

    func testTheFirstFingerLeavingEndsItLiftedOnce() {
        let (a, frames) = under()
        let two = Array(frames.last!.touches.prefix(2))
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: two)), [.ended(spread(3), reason: .lifted)])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: Array(two.prefix(1)))), [])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.02, touches: [])), [])
    }

    func testAFingerLandingInterruptsIt() {
        let (a, frames) = under()
        let more = frames.last!.touches + [TouchPoint(id: 99, x: 0.9, y: 0.9)]
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: more)), [.ended(spread(3), reason: .interrupted)])
    }

    /// One finger lifts and another lands between two frames: the same count, but the spread would jump.
    func testAFingerReplacedBetweenTwoFramesInterruptsIt() {
        let (a, frames) = under()
        var other = frames.last!.touches
        other[0] = TouchPoint(id: 99, x: 0.9, y: 0.9)
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: other)), [.ended(spread(3), reason: .interrupted)])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: other)), [])
    }

    func testResetReconfigureAndCloseInterruptIt() {
        var (a, _) = under()
        XCTAssertEqual(a.reset(), [.ended(spread(3), reason: .interrupted)])
        XCTAssertEqual(a.reset(), [])
        (a, _) = under()
        XCTAssertEqual(a.configure(activeTriggers: [spread(3)], settings: settings), [.ended(spread(3), reason: .interrupted)])
        (a, _) = under()
        XCTAssertEqual(a.close(), [.ended(spread(3), reason: .interrupted)])
    }

    func testTimeGoingBackwardsInterruptsIt() {
        let (a, frames) = under()
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 0.0001, touches: frames.last!.touches)),
                       [.ended(spread(3), reason: .interrupted)])
    }

    func testAGoneDeviceInterruptsItsSpreadOnly() {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: [spread(3)], settings: settings)
        let other = TouchDevice(id: 8, kind: .builtInTrackpad, width: 120, height: 75)
        sessions.setDevices([Self.magicTrackpad, other])
        var list: [GestureEvent] = []
        var frames = spreading(3, [1, 1, 1.4, 2.0, 2.4], device: Self.magicTrackpad)
        frames.removeLast()
        for var frame in frames {
            frame.device = Self.magicTrackpad.id
            list += sessions.processEvents(frame) { _ in true }
        }
        XCTAssertTrue(list.contains { if case .began = $0 { return true } else { return false } })
        let ended = sessions.setDevices([other])
        XCTAssertEqual(ended.map(\.device), [Self.magicTrackpad.id])
        XCTAssertEqual(ended.map(\.event), [.ended(spread(3), reason: .interrupted)])
    }

    /// A pause in the middle of a touch with the spread armed: the recognizer itself ends the touch as lifted when its
    /// fingers go, as interrupted when the arbiter ends it; refused, it never begins.
    func testRefusedItNeverBeginsAndFailsForTheSession() {
        let frames = spreading(3, [1, 1, 1.4, 2.0, 2.4, 3.0], device: nil)
        let list = events(arbiter([spread(3)]), frames, accept: false)
        XCTAssertNil(firstBegan(list))
        XCTAssertTrue(list.isEmpty)
    }

    // MARK: - A rotation that went on is no spread

    /// Rotates 60 degrees in the first 12 steps, and only then draws the fingers together: a rotation that closes.
    private func rotationThenClosing(_ fingers: Int, device: TouchDevice?, turned: Double = 60) -> [TouchFrame] {
        RotateTests.hand(fingers, device: device, steps: 40) { f in
            let turnPart = min(f / 0.3, 1)
            let closing = max(0, (f - 0.3) / 0.7)
            return RotateTests.Pose(degrees: turned * turnPart, spread: 1 - 0.6 * closing)
        }
    }

    /// A touch that was already recognizable as a rotation is never a spread; the armed pinch still fires on it, as it
    /// does today. Beside it, a spread is armed in the same arbiter.
    func testARotationThatThenClosesBeginsNoSpreadButItsPinchFires() {
        for device in Self.devices {
            for n in 2...5 {
                let frames = rotationThenClosing(n, device: device)
                let label = "\(n) fingers, \(String(describing: device?.kind))"
                let pinchOnly = firstFired(events(arbiter(pinches(n), device: device), frames))
                XCTAssertNotNil(pinchOnly, "\(label): the pinch fires on it")
                let both = events(arbiter(pinches(n).union([spread(n)]), device: device), frames)
                XCTAssertNil(firstBegan(both), "\(label): no spread")
                XCTAssertEqual(firstFired(both)?.trigger, pinchOnly?.trigger, label)
                XCTAssertEqual(firstFired(both)?.index, pinchOnly?.index, "\(label): on the same frame")
                XCTAssertNil(firstBegan(events(arbiter([spread(n)], device: device), frames)), label)
                let r = SpreadRecognizer(fingers: n, device: device, settings: settings)
                r.begin(at: frames[0])
                for frame in frames.dropFirst() where !frame.touches.isEmpty { r.update(with: frame) }
                XCTAssertEqual(r.miss, .spreadAfterRotation, label)
            }
        }
    }

    /// A pinch that turns a little (under the rotation's threshold) still begins its spread, on the pinch's frame.
    func testAPinchThatTurnsALittleStillBeginsItsSpread() {
        for device in Self.devices {
            for n in 2...5 {
                let frames = RotateTests.hand(n, device: device) { RotateTests.Pose(degrees: 15 * $0, spread: 1 + 1.5 * $0) }
                let label = "\(n) fingers, \(String(describing: device?.kind))"
                let fired = firstFired(events(arbiter(pinches(n), device: device), frames))
                let began = firstBegan(events(arbiter([spread(n)], device: device), frames))
                XCTAssertNotNil(fired, label)
                XCTAssertEqual(began?.trigger, spread(n), label)
                XCTAssertEqual(began?.index, fired?.index, label)
            }
        }
    }

    /// The rotation's own failures mean "no rotation" and never fail the spread: a turn that came too late (the centre
    /// travelled) or with the spread changing at once is no reason.
    func testARotationThatCouldNeverBeOneDoesNotFailTheSpread() {
        let frames = RotateTests.hand(3, device: nil) { f in
            RotateTests.Pose(degrees: 80 * f, spread: 1 + 1.5 * f, drift: (x: 0, y: 0))
        }
        // The spread changes by 35 % in the very frames the fingers turn: the rotation fails on its spread.
        let list = events(arbiter([spread(3)]), frames)
        XCTAssertEqual(firstBegan(list)?.trigger, spread(3))
    }

    // MARK: - The checks of a spread that has begun

    func testAnUnmeasurableSpreadAtThePinchFailsForTheSession() {
        // The fingers go from their size to one point in one frame: the pinch fires inward, the spread cannot begin.
        let frames = spreading(3, [1, 1, 1, 0, 0.5, 1, 2, 3], device: Self.magicTrackpad)
        let r = SpreadRecognizer(fingers: 3, device: Self.magicTrackpad, settings: settings)
        r.begin(at: frames[0])
        for frame in frames.dropFirst() where !frame.touches.isEmpty { r.update(with: frame) }
        XCTAssertEqual(r.miss, .spreadUnmeasurable)
        XCTAssertEqual(r.state, .failed)
        XCTAssertNil(firstBegan(events(arbiter([spread(3)], device: Self.magicTrackpad), frames)), "never on a later frame")
        XCTAssertEqual(firstFired(events(arbiter(pinches(3), device: Self.magicTrackpad), frames))?.trigger, pinch(3, .inward))
        XCTAssertEqual(GestureMiss.spreadUnmeasurable.message,
                       "The fingers were too close together to measure how far apart they were, so it was not a spread.")
        XCTAssertEqual(GestureMiss.spreadAfterRotation.message,
                       "The fingers had turned like a rotation before they moved apart or together, so it was not a spread.")
        XCTAssertEqual(Loc.$override.withValue("de") { GestureMiss.spreadAfterRotation.message },
                       "Die Finger hatten sich wie bei einem Drehen gedreht, bevor sie sich auseinander- oder zusammenbewegten, daher war es kein Spreizen.")
    }

    /// A full range that is no number, or no growth, is a doubling.
    func testAFullRangeThatIsNoNumberIsADoubling() {
        let frames = spreading(3, [1, 1, 1.4, 2.8, 5.6, 5.6], device: nil)
        for ratio in [Double.nan, .infinity, 1, 0, -3] {
            var odd = settings
            odd.continuous.spreadFullRangeRatio = ratio
            let a = GestureArbiter(settings: odd, device: nil)
            a.configure(activeTriggers: [spread(3)], settings: odd)
            let values = progresses(events(a, frames))
            XCTAssertEqual(values.last ?? .nan, 2, accuracy: 1e-6, "\(ratio)")
        }
    }

    /// Two fingers up and a foreign one down in the same frame is a finger landing, not a lift: the same in the slide,
    /// the turn and the spread, which share one helper. A plain lift stays a lift.
    func testTwoFingersUpAndAnotherDownIsAnInterruptionForSlideTurnAndSpread() {
        func slideFrames() -> [TouchFrame] {
            (0..<25).map { i in
                let touches = (0..<3).map { TouchPoint(id: $0 + 1, x: 0.3 + Double($0) * 0.05, y: 0.2 + Double(i) * 0.02) }
                return TouchFrame(timestamp: Double(i) * 0.015, touches: touches)
            }
        }
        let cases: [(String, Trigger, [TouchFrame])] = [
            ("slide", .trackpadSlide(fingers: 3, axis: .vertical), slideFrames()),
            ("turn", .trackpadTurn(fingers: 3), RotateTests.turning(3, -150, device: Self.magicTrackpad)),
            ("spread", spread(3), spreading(3, [1, 1, 1.4, 2.0, 2.4, 2.6], device: Self.magicTrackpad))
        ]
        for (name, trigger, all) in cases {
            for plain in [true, false] {
                let a = arbiter([trigger], device: Self.magicTrackpad)
                let frames = all.filter { !$0.touches.isEmpty }
                var began = false
                for frame in frames where !began {
                    began = a.processEvents(frame).contains { if case .began = $0 { return true } else { return false } }
                }
                XCTAssertTrue(began, name)
                let last = frames.last!.touches
                var touches = Array(last.prefix(1))
                if !plain { touches.append(TouchPoint(id: 99, x: 0.9, y: 0.9)) }
                let end = a.processEvents(TouchFrame(timestamp: 5, touches: touches))
                XCTAssertEqual(end, [.ended(trigger, reason: plain ? .lifted : .interrupted)], "\(name), plain lift: \(plain)")
            }
        }
    }

    // MARK: - Why it did not begin

    func testTheMissesArePinchesAndTheKindIsNamed() {
        func miss(_ frames: [TouchFrame], _ fingers: Int = 3) -> GestureMiss? {
            let r = SpreadRecognizer(fingers: fingers, settings: settings)
            r.begin(at: frames[0])
            for frame in frames.dropFirst() {
                if frame.touches.isEmpty { r.end(at: frame.timestamp) } else { r.update(with: frame) }
            }
            return r.miss
        }
        guard case .pinchTooSmall(let change, let needed)? = miss(spreading(3, to: 1.2, device: nil)) else { return XCTFail() }
        XCTAssertEqual(change, 0.2, accuracy: 1e-6)
        XCTAssertEqual(needed, 0.35)
        XCTAssertEqual(miss(spreading(2, to: 2, device: nil), 3), .tooFewFingers(touched: 2))
        XCTAssertEqual(miss(spreading(4, to: 2, device: nil), 3), .tooManyFingers(touched: 4))
        let travelling = RotateTests.hand(3, device: nil) { RotateTests.Pose(spread: 1 + $0, drift: (x: 60 * $0, y: 0)) }
        XCTAssertEqual(miss(travelling), .pinchMoved)
        XCTAssertEqual(GestureKind.spread(fingers: 3).title, "3-finger spread")
        XCTAssertEqual(GestureKind(spread(4)), .spread(fingers: 4))
        XCTAssertEqual(GestureKind.spread(fingers: 4).fingers, 4)
        XCTAssertEqual(SpreadRecognizer(fingers: 3, settings: settings).kind, .spread(fingers: 3))
    }

    // MARK: - Format

    func testJSONRoundTripsAndIsLenient() throws {
        let json = #"{"trackpadSpread":{"fingers":3}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), spread(3))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(spread(5)), as: UTF8.self), #"{"trackpadSpread":{"fingers":5}}"#)
        let rule = Rule(name: "Volume", trigger: spread(3), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule)), rule)
        XCTAssertEqual(ConfigSchema.currentVersion, 1, "new cases only: no schema bump")
        // Without its count a spread cannot be read: the rule is kept unread, never run (ADR-0030).
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadSpread":{}}"#.utf8)))
    }

    func testIsContinuousDoesNotHoldThePointerAndIsIndexed() {
        XCTAssertTrue(spread(3).isContinuous)
        XCTAssertFalse(spread(3).holdsPointer)
        XCTAssertEqual(spread(3).sourceModuleID, "trackpad")
        XCTAssertEqual(spread(3).followAxis, .horizontal, "a list for window switching lies along the width")
        let good = Rule(name: "v", trigger: spread(2), actions: [.adjustLevel(level: .brightness)])
        XCTAssertTrue(good.isWellFormed)
        XCTAssertEqual(good.followedLevel, .brightness)
        let windows = Rule(name: "w", trigger: spread(4), actions: [.switchWindows(style: .windows, pick: .lift)])
        XCTAssertTrue(windows.isWellFormed)
        XCTAssertEqual(windows.followedTarget, FollowedTarget.windows(style: .windows, pick: .lift))
        XCTAssertFalse(Rule(name: "x", trigger: spread(2), actions: [.hideFrontApp]).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: spread(2), actions: []).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: pinch(2, .outward), actions: [.adjustLevel(level: .volume)]).isWellFormed)
        let index = RuleIndex(rules: [good, Rule(name: "x", trigger: spread(5), actions: [.hideFrontApp])], excludedApps: [])
        XCTAssertEqual(index.activeTriggers, [spread(2)], "a rule that is not well formed arms nothing")
        XCTAssertEqual(index.match(spread(2), frontBundleID: nil)?.name, "v")
    }

    /// A spread encodes to atoms no older rule had; the older encodings are pinned in `SlideTests`, `TurnTests` and
    /// the approval tests, and stay as they were.
    func testFingerprintOfASpreadIsPinned() {
        func encoding(_ rule: Rule) -> String { String(decoding: RuleFingerprint.canonicalEncoding(of: rule), as: UTF8.self) }
        let two = Rule(name: "n", trigger: spread(2), actions: [.adjustLevel(level: .volume)])
        let three = Rule(name: "n", trigger: spread(3), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(encoding(three),
                       "14:dexterity-rule1:17:trigger14:trackpadSpread1:310:onlyInApps1:010:exceptApps1:07:actions1:111:adjustLevel6:volume16:allowExternalRun5:false")
        XCTAssertEqual(three.fingerprint.value, "v1:91346397f792344c25dfcb75aa9714f85199c3f67db84bbb8e9ee135c1c48164")
        XCTAssertEqual(two.fingerprint.value, "v1:241380433fd9d2bef3af192c65f0d882e61fb494afa551a65f6a4e320c9b2bb1")
        var pinched = three
        pinched.trigger = pinch(3, .outward)
        XCTAssertNotEqual(pinched.fingerprint, three.fingerprint)
        var turned = three
        turned.trigger = .trackpadTurn(fingers: 3)
        XCTAssertNotEqual(turned.fingerprint, three.fingerprint)
        XCTAssertFalse(three.needsApproval, "a level runs no code")
        let windows = Rule(name: "n", trigger: spread(3), actions: [.switchWindows(style: .windows, pick: .lift)])
        XCTAssertEqual(windows.fingerprint.value, "v1:76902d36382d544fac339175cea7b5472ed9a21149f5b2120b2ab5174c1a40e7")
        XCTAssertFalse(windows.needsApproval)
        // The encodings of the rules before it are unchanged.
        let left = Rule(name: "n", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .brightness)])
        XCTAssertEqual(left.fingerprint.value, "v1:f99a0cad44d2ba8ee377ce45b659987abf94461aa94807568a59ce81c1bb078f")
        let turn = Rule(name: "n", trigger: .trackpadTurn(fingers: 3), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(turn.fingerprint.value, "v1:e486f65b42ff8d0e7d5504ca8e7ff95fa870f75733738adc4e04863b23a24ca7")
        let pinchRule = Rule(name: "n", trigger: pinch(3, .outward), actions: [.hideFrontApp])
        XCTAssertTrue(encoding(pinchRule).hasPrefix("14:dexterity-rule1:17:trigger13:trackpadPinch1:33:out"), encoding(pinchRule))
    }

    // MARK: - No ready-made rule

    func testThereIsNoReadyMadeSpreadRule() {
        XCTAssertFalse(RuleFile.defaultRules.rules.contains { $0.trigger.isSpread }, "ADR-0044 names two ready-made rules")
        XCTAssertFalse(RuleIndex(rules: RuleFile.defaultRules.rules, excludedApps: []).activeTriggers.contains { $0.isSpread })
    }

    // MARK: - The Rules window

    func testAChosenSpreadGetsAdjustVolume() {
        var draft = RuleDraft()
        draft.setTrigger(spread(3))
        XCTAssertEqual(draft.actions.map(\.action), [.adjustLevel(level: .volume)])
        XCTAssertTrue(draft.problems.isEmpty)
        XCTAssertEqual(draft.rule?.trigger, spread(3))
        var mixed = RuleDraft(actions: [DraftAction(action: .hideFrontApp)])
        mixed.setTrigger(spread(2))
        XCTAssertEqual(mixed.actions.map(\.action), [.hideFrontApp])
        XCTAssertEqual(mixed.problems, [.continuousNeedsOneLevel])
    }

    func testTheSpreadEntriesSitUnderPinchMarkedAndNeverRecorded() {
        for n in 2...5 {
            let entry = TriggerCatalog.entry(for: spread(n))
            XCTAssertEqual(entry.group, .pinch)
            XCTAssertTrue(entry.followsFingers)
            XCTAssertFalse(entry.symbol.isEmpty)
            XCTAssertTrue(TriggerCatalog.entries.contains { $0.trigger == spread(n) })
            XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains(spread(n)))
            XCTAssertTrue(TriggerCatalog.spreadTriggers.contains(spread(n)))
        }
        XCTAssertFalse(TriggerCatalog.entry(for: pinch(3, .outward)).followsFingers)
        XCTAssertEqual(spread(3).title, "3-finger spread")
        XCTAssertEqual(Loc.$override.withValue("de") { self.spread(3).title }, "Spreizen als Regler mit 3 Fingern")
        XCTAssertEqual(Loc.$override.withValue("ru") { self.spread(4).title }, "Разведение 4 пальцами как регулятор")
        XCTAssertEqual(TriggerCatalog.search("3 spread").map(\.trigger).filter { $0.isSpread }, [spread(3)])
        XCTAssertTrue(TriggerCatalog.search("apart").map(\.trigger).contains(spread(5)))
        let groups = TriggerCatalog.entries.map(\.group)
        XCTAssertEqual(groups, groups.sorted { TriggerCatalog.Group.allCases.firstIndex(of: $0)! < TriggerCatalog.Group.allCases.firstIndex(of: $1)! })
    }

    /// macOS meanwhile: two fingers zoom, four and five fingers open Apps / show the desktop; three have nothing.
    func testMacOSZoomAppsAndShowDesktopAreWarnedAbout() {
        var uses: [SystemGestureUse] = []
        for direction in PinchDirection.allCases { uses.append(SystemGestureUse(.zoom, pinch(2, direction))) }
        uses.append(SystemGestureUse(.apps, pinch(4, .inward)))
        uses.append(SystemGestureUse(.showDesktop, pinch(4, .outward)))
        uses.append(SystemGestureUse(.apps, pinch(5, .inward)))
        XCTAssertEqual(SystemGestureMap.gestures(using: spread(2), in: uses), [.zoom])
        XCTAssertEqual(SystemGestureMap.gestures(using: spread(3), in: uses), [])
        XCTAssertEqual(Set(SystemGestureMap.gestures(using: spread(4), in: uses)), [.apps, .showDesktop])
        XCTAssertEqual(SystemGestureMap.gestures(using: spread(5), in: uses), [.apps])
        var draft = RuleDraft()
        draft.setTrigger(spread(2))
        XCTAssertEqual(RuleWarnings.check(draft, against: [], systemGestures: uses), [.systemGesture(.zoom)])
        draft.setTrigger(spread(3))
        XCTAssertEqual(RuleWarnings.check(draft, against: [], systemGestures: uses), [])
        draft.enabled = false
        draft.setTrigger(spread(2))
        XCTAssertEqual(RuleWarnings.check(draft, against: [], systemGestures: uses), [], "a rule that is off collides with nothing")
    }

    /// With the Mac's real defaults (read through the map, never from the user's preferences): 4 and 5 fingers.
    func testTheDefaultsOfMacOSWarnForFourAndFiveFingers() {
        let defaults = SystemGestureMap.uses(TrackpadPreferences(builtIn: [:]))
        XCTAssertTrue(SystemGestureMap.gestures(using: spread(2), in: defaults).contains(.zoom))
        XCTAssertTrue(SystemGestureMap.gestures(using: spread(4), in: defaults).contains(.showDesktop))
        XCTAssertTrue(SystemGestureMap.gestures(using: spread(5), in: defaults).contains(.apps))
        XCTAssertTrue(SystemGestureMap.gestures(using: spread(3), in: defaults).isEmpty)
    }

    /// A spread and a pinch of the same fingers, in apps that overlap: both rules say so, naming the other.
    func testASpreadAndItsPinchesWarnEachOther() {
        let spreadRule = Rule(name: "Volume", trigger: spread(3), actions: [.adjustLevel(level: .volume)])
        let outward = Rule(name: "Out", trigger: pinch(3, .outward), actions: [.hideFrontApp])
        let inward = Rule(name: "In", trigger: pinch(3, .inward), actions: [.hideFrontApp])
        let four = Rule(name: "Four", trigger: pinch(4, .outward), actions: [.hideFrontApp])
        var drafting = RuleDraft(rule: spreadRule)
        XCTAssertEqual(RuleWarnings.check(drafting, against: [spreadRule, outward, inward, four]).compactMap { w -> String? in
            if case .pinchFollowedInstead(_, let name, true) = w { return name } else { return nil }
        }.sorted(), ["In", "Out"])
        XCTAssertEqual(RuleWarnings.check(RuleDraft(rule: outward), against: [spreadRule, outward, inward]),
                       [.pinchFollowedInstead(ruleID: spreadRule.id, ruleName: "Volume", draftIsTheSpread: false)])
        var off = outward
        off.enabled = false
        XCTAssertTrue(RuleWarnings.check(drafting, against: [off]).isEmpty, "a rule that is off takes nothing")
        var elsewhere = outward
        elsewhere.onlyInApps = ["com.apple.Safari"]
        drafting.scope = .onlyIn
        drafting.apps = ["com.apple.Notes"]
        XCTAssertTrue(RuleWarnings.check(drafting, against: [elsewhere]).isEmpty, "other apps")
        drafting.apps = ["com.apple.Safari"]
        XCTAssertEqual(RuleWarnings.check(drafting, against: [elsewhere]).count, 1)
        // A pinch rule that is not well formed never runs and takes nothing.
        let inScope = AppScope(only: nil, except: nil)
        XCTAssertEqual(RuleWarnings.pinchesTakenOver(trigger: spread(2), scope: inScope, excluding: nil, in: []).count, 0)
        XCTAssertTrue(RuleWarnings.pinchesTakenOver(trigger: spread(1), scope: inScope, excluding: nil, in: [Rule(name: "P", trigger: pinch(1, .outward), actions: [.hideFrontApp])]).isEmpty,
                      "armed for 2-5 fingers only")
        XCTAssertEqual(RuleWarning.pinchFollowedInstead(ruleID: UUID(), ruleName: "Out", draftIsTheSpread: true).message,
                       "Where this rule works, the pinch rule “Out” never runs: the spread takes the same fingers.")
        XCTAssertEqual(RuleWarning.pinchFollowedInstead(ruleID: UUID(), ruleName: "Volume", draftIsTheSpread: false).message,
                       "Where the spread rule “Volume” works, this pinch never runs: the spread takes the same fingers.")
        // The slide's and the turn's warnings are untouched by it.
        XCTAssertTrue(RuleWarnings.takenOver(trigger: spread(3), scope: inScope, excluding: nil, in: [outward]).isEmpty)
        XCTAssertTrue(RuleWarnings.rotationsTakenOver(trigger: spread(3), scope: inScope, excluding: nil, in: [outward]).isEmpty)
    }

    // MARK: - The Touch Visualizer

    func testTheCheckArmsASpreadOnlyWhereARuleHasIt() {
        XCTAssertFalse(TouchDiagnostics.checkedTriggers(for: []).contains { $0.isSpread })
        let armed = TouchDiagnostics.checkedTriggers(for: [spread(2)])
        XCTAssertEqual(armed.filter { $0.isSpread }, [spread(2)])
        // It leaves everything else as it was.
        XCTAssertEqual(armed.subtracting([spread(2)]), TouchDiagnostics.checkedTriggers(for: []))
    }

    func testTheReadoutNamesTheSpreadAndItsEnd() {
        XCTAssertEqual(SlideReadout(trigger: spread(3), progress: 0.5).sentence, "3-finger spread: 50 % of the full range so far.")
        XCTAssertEqual(SlideReadout(trigger: spread(3), progress: -1.25, ended: .lifted).sentence,
                       "3-finger spread: ended when the fingers lifted, at -125 % of the full range.")
        XCTAssertEqual(SlideReadout(trigger: spread(3), progress: 0.2, ended: .interrupted).sentence,
                       "3-finger spread: interrupted (a finger landed or the gesture was stopped), at 20 % of the full range.")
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

    private func replayEvents(_ recording: TouchRecording, _ triggers: Set<Trigger>, accept: Bool = true,
                              device: TouchDevice? = nil) -> [(index: Int, event: GestureEvent)] {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: triggers, settings: settings)
        var frames = recording.frames
        if let device {
            sessions.setDevices([device])
            frames = frames.map { var f = $0; f.device = device.id; return f }
        } else {
            let described = Dictionary((recording.header.devices ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            sessions.setDevices(Set(frames.compactMap(\.device)).sorted().map { described[$0] ?? TouchDevice(id: $0, kind: .unknown) })
        }
        var list: [(Int, GestureEvent)] = []
        for (index, frame) in frames.enumerated() {
            for event in sessions.processEvents(frame, shouldBegin: { _ in accept }) { list.append((index, event)) }
        }
        if let last = frames.last, !last.touches.isEmpty {
            for event in sessions.processEvents(TouchFrame(timestamp: last.timestamp + 0.01, touches: [], device: last.device),
                                                shouldBegin: { _ in accept }) { list.append((frames.count, event)) }
        }
        return list
    }

    /// Every real pinch (2 fingers, in and out, turning as they go): with the spread of its count armed and accepted,
    /// it begins that spread on the frame its pinch fires and fires nothing; refused, its own pinch fires on that
    /// frame; armed alone, with every spread, or with every pinch and rotation too; on the recording's own device
    /// and as each kind of trackpad. Apart is more on the real hands as well.
    func testEveryRealPinchBeginsItsSpreadAndFiresItsPinchWhenRefused() throws {
        var checked = 0
        for (name, recording) in try fixtures() {
            guard case .trackpadPinch(let fingers, let direction)? = recording.header.expected else { continue }
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let label = "\(name) \(device.map { "\($0.kind)" } ?? "as recorded")"
                let rotations = Set(RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: fingers, direction: $0) })
                let pinched = firstFired(replayEvents(recording, pinches(fingers).union(rotations), device: device))
                XCTAssertEqual(pinched?.trigger, recording.header.expected, label)
                let everyRotation = Set((2...5).flatMap { n in RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: n, direction: $0) } })
                for armed in [[spread(fingers)], [spread(fingers)] + Array(pinches(fingers)),
                              Array(everySpread) + Array(everyPinch) + Array(everyRotation)] as [[Trigger]] {
                    let accepted = replayEvents(recording, Set(armed), device: device)
                    XCTAssertEqual(firstBegan(accepted)?.trigger, spread(fingers), "\(label), \(armed.count) armed")
                    XCTAssertEqual(accepted.filter { if case .began = $0.event { return true } else { return false } }.count, 1, label)
                    XCTAssertNil(firstFired(accepted), "\(label): a spread that began takes its pinch")
                    XCTAssertEqual(ended(accepted), [.lifted], "\(label): ended once, by the lift")
                    if armed.count > 1 {
                        XCTAssertEqual(firstBegan(accepted)?.index, pinched?.index, "\(label): on the frame its pinch fires")
                        let refused = replayEvents(recording, Set(armed), accept: false, device: device)
                        XCTAssertNil(firstBegan(refused), label)
                        XCTAssertEqual(firstFired(refused)?.trigger, recording.header.expected, "\(label): refused, its pinch fires")
                        XCTAssertEqual(firstFired(refused)?.index, pinched?.index, "\(label): on the same frame")
                    }
                    if armed.count == 1 {
                        let last = progresses(accepted).last ?? 0
                        XCTAssertEqual(last > 0, direction == .outward, "\(label): apart is more (\(last))")
                    }
                }
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 9 * 2, "the 2-finger pinches are among the fixtures")
    }

    /// With every spread armed and nothing else, no scroll, tap, rest, hold, swipe, rotation or pointing begins one:
    /// only the real pinches do.
    func testNothingButAPinchBeginsASpread() throws {
        var pinchesSeen = 0, others = 0
        for (name, recording) in try fixtures() {
            let isPinch: Bool
            if case .trackpadPinch? = recording.header.expected { isPinch = true } else { isPinch = false }
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let began = firstBegan(replayEvents(recording, everySpread, device: device))
                if isPinch {
                    XCTAssertNotNil(began, "\(name) \(String(describing: device?.kind))")
                    pinchesSeen += 1
                } else {
                    XCTAssertNil(began, "\(name) \(String(describing: device?.kind)): \(String(describing: recording.header.expected)) must not begin a spread")
                    others += 1
                }
            }
        }
        XCTAssertGreaterThanOrEqual(pinchesSeen, 9)
        XCTAssertGreaterThan(others, 300)
    }

    /// Armed beside the rotation of its count, as the real session has it for a rotation rule (or beside a turn), no
    /// real rotation begins a spread: the rotation is recognized long before the fingers have drawn together by 35 %.
    func testBesideItsRotationOrTurnNoRealRotationBeginsASpread() throws {
        let everyRotation = Set((2...5).flatMap { n in RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: n, direction: $0) } })
        let everyTurn = Set((2...5).map { Trigger.trackpadTurn(fingers: $0) })
        var checked = 0
        for (name, recording) in try fixtures() {
            guard case .trackpadRotate(let fingers, _)? = recording.header.expected else { continue }
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let label = "\(name) \(String(describing: device?.kind))"
                let rotated = replayEvents(recording, everySpread.union(everyRotation), device: device)
                XCTAssertNil(firstBegan(rotated), "\(label): beside its rotation")
                XCTAssertEqual(firstFired(rotated)?.trigger, recording.header.expected, label)
                let turned = replayEvents(recording, everySpread.union([.trackpadTurn(fingers: fingers)]), device: device)
                XCTAssertEqual(firstBegan(turned)?.trigger, .trackpadTurn(fingers: fingers), "\(label): beside its turn")
                XCTAssertEqual(turned.filter { if case .began = $0.event { return true } else { return false } }.count, 1, label)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 40)
    }

    /// With no spread armed nothing is built for it and nothing of it ever happens: every fixture replays with the
    /// discrete gestures of every kind armed and no continuous event at all.
    func testWithNoSpreadArmedNothingChanges() throws {
        let everyThing = everyPinch.union((2...5).flatMap { n in RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: n, direction: $0) } })
            .union((3...5).flatMap { n in SwipeDirection.allCases.map { Trigger.trackpadSwipe(fingers: n, direction: $0) } })
        XCTAssertFalse(arbiter(everyThing).recognizers.contains { $0 is SpreadRecognizer })
        for (name, recording) in try fixtures() {
            let list = replayEvents(recording, everyThing)
            XCTAssertFalse(list.contains { if case .began = $0.event { return true } else { return false } }, name)
            XCTAssertTrue(ended(list).isEmpty, name)
        }
    }

    /// How far the real pinches spread after the spread begins, in doublings: the numbers to judge the full range by.
    /// Printed; the bounds only say the fixtures were measured.
    func testHowFarTheRealPinchesSpreadAfterTheStart() throws {
        var rows: [String] = []
        var finals: [Double] = []
        for (name, recording) in try fixtures() {
            guard case .trackpadPinch? = recording.header.expected else { continue }
            let values = progresses(replayEvents(recording, everySpread))
            let last = values.last ?? 0
            rows.append("\(name): after the start \(Int((abs(last) * 100).rounded())) % of the range, \(values.count) frames")
            finals.append(abs(last))
        }
        XCTAssertGreaterThanOrEqual(finals.count, 9)
        let sorted = finals.sorted()
        print("SPREAD after the start, real pinches (percent of a doubling): min \(Int(sorted.first! * 100)), median \(Int(sorted[sorted.count / 2] * 100)), max \(Int(sorted.last! * 100))\n" + rows.joined(separator: "\n"))
    }
}
