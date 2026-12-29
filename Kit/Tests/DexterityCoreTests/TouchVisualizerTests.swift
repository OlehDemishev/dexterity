import XCTest
@testable import DexterityCore

private func frame(_ t: Double, _ points: [(Double, Double)], device: Int? = nil, firstID: Int = 1) -> TouchFrame {
    TouchFrame(timestamp: t, touches: points.enumerated().map { TouchPoint(id: firstID + $0.offset, x: $0.element.0, y: $0.element.1) },
               device: device)
}

private func row(_ count: Int, x: Double = 0.3, y: Double = 0.5, dx: Double = 0) -> [(Double, Double)] {
    (0..<count).map { (x + Double($0) * 0.05 + dx, y) }
}

/// Recognizers say why they failed (#54): the touch visualizer shows these words, and they are the
/// recognizers' own, with the thresholds they used.
final class GestureMissTests: XCTestCase {
    private let settings = GestureSettings()
    private let trackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 156, height: 110)

    func testTapMisses() {
        let tap = TapRecognizer(fingers: 2, settings: settings)
        tap.begin(at: frame(0, row(2)))
        tap.update(with: frame(0.05, row(2, dx: 0.05)))
        XCTAssertEqual(tap.state, .failed)
        XCTAssertEqual(tap.miss, .tapMoved(limit: 0.04))
        XCTAssertEqual(tap.kind, .tap(fingers: 2))

        tap.begin(at: frame(1, row(2)))
        XCTAssertNil(tap.miss, "a new session forgets the last reason")
        tap.update(with: frame(1.3, row(2)))
        XCTAssertEqual(tap.miss, .tapTooLong(limit: 0.25))

        // Three fingers down, the fourth comes when the tap's time is over.
        let four = TapRecognizer(fingers: 4, settings: settings)
        four.begin(at: frame(0, row(3)))
        four.update(with: frame(0.3, row(4)))
        XCTAssertEqual(four.miss, .tapLastFingerLate(limit: 0.25))

        four.begin(at: frame(0, row(4)))
        four.update(with: frame(0.05, row(5)))
        XCTAssertEqual(four.miss, .tooManyFingers(touched: 5))

        four.begin(at: frame(0, row(3)))
        four.end(at: 0.1)
        XCTAssertEqual(four.miss, .tooFewFingers(touched: 3))

        four.begin(at: frame(0, row(4)))
        four.end(at: 0.1)
        XCTAssertEqual(four.state, .recognized(.trackpadTap(fingers: 4)))
        XCTAssertNil(four.miss, "recognized: no reason")
    }

    func testSwipeAndPinchMisses() throws {
        let swipe = SwipeRecognizer(fingers: 3, directions: [.left], settings: settings)
        swipe.begin(at: frame(0, row(3)))
        swipe.update(with: frame(0.05, row(3, dx: 0.05)))
        swipe.end(at: 0.1)
        guard case .swipeTooShort(let moved, let needed)? = swipe.miss else { return XCTFail("\(String(describing: swipe.miss))") }
        XCTAssertEqual(moved, 0.05, accuracy: 1e-9)
        XCTAssertEqual(needed, 0.12)

        swipe.begin(at: frame(0, row(3)))
        swipe.update(with: frame(0.05, row(3, dx: 0.2)))
        XCTAssertEqual(swipe.miss, .otherDirection, "a swipe right with only a rule for left")

        swipe.begin(at: frame(0, row(2)))
        swipe.end(at: 0.1)
        XCTAssertEqual(swipe.miss, .tooFewFingers(touched: 2))

        let pinch = PinchRecognizer(fingers: 3, directions: [.inward, .outward], settings: settings)
        pinch.begin(at: frame(0, row(3)))
        pinch.update(with: frame(0.05, row(3, dx: 0.2)))
        XCTAssertEqual(pinch.miss, .pinchMoved)

        pinch.begin(at: frame(0, row(3)))
        pinch.end(at: 0.1)
        XCTAssertEqual(pinch.miss, .pinchTooSmall(change: 0, needed: 0.35))
    }

    func testEdgeSlideMisses() throws {
        let edge = EdgeSlideRecognizer(edges: [.left, .right], device: trackpad, settings: settings)
        XCTAssertEqual(edge.kind, .edgeSlide)

        edge.begin(at: frame(0, [(0.5, 0.5)]))
        guard case .edgeOutsideStrip(let distance?, let strip?)? = edge.miss else { return XCTFail("\(String(describing: edge.miss))") }
        XCTAssertEqual(distance, 78, accuracy: 1e-9)
        XCTAssertEqual(strip, 12, accuracy: 1e-9)

        edge.begin(at: frame(0, row(2)))
        XCTAssertEqual(edge.miss, .edgeNotAlone(fingers: 2))

        edge.begin(at: frame(0, [(0.99, 0.5)]))
        edge.update(with: frame(0.05, [(0.99, 0.5), (0.5, 0.5)]))
        XCTAssertEqual(edge.miss, .edgeSecondFinger)

        edge.begin(at: frame(0, [(0.99, 0.5)]))
        edge.update(with: frame(0.9, [(0.99, 0.5)]))
        XCTAssertEqual(edge.miss, .edgeTooSlow(limit: 0.8))

        edge.begin(at: frame(0, [(0.99, 0.5)]))
        edge.update(with: frame(0.05, [(0.95, 0.5)]))
        guard case .edgeAcross(let angle, let limit)? = edge.miss else { return XCTFail("\(String(describing: edge.miss))") }
        XCTAssertEqual(angle, 90, accuracy: 1e-9)
        XCTAssertEqual(limit, 30)

        edge.begin(at: frame(0, [(0.99, 0.5)]))
        edge.end(at: 0.1)
        XCTAssertEqual(edge.miss, .edgeLiftedEarly)

        // A slide that began and ended is no miss.
        edge.begin(at: frame(0, [(0.99, 0.5)]))
        edge.update(with: frame(0.05, [(0.99, 0.6)]))
        XCTAssertEqual(edge.state, .began(.trackpadEdgeSlide(edge: .right)))
        edge.end(at: 0.2)
        XCTAssertNil(edge.miss)

        // Without the device's size there are no millimetres to say.
        let unsized = EdgeSlideRecognizer(edges: [.left], device: nil, settings: settings)
        unsized.begin(at: frame(0, [(0.5, 0.5)]))
        XCTAssertEqual(unsized.miss, .edgeOutsideStrip(distanceMM: nil, stripMM: nil))
    }

    func testMessagesAreWholeSentencesInTheAppsLanguage() {
        XCTAssertEqual(GestureMiss.tapMoved(limit: 0.04).message, "The fingers moved too far for a tap: more than 4% of the trackpad.")
        XCTAssertEqual(GestureMiss.tapTooLong(limit: 0.25).message, "The fingers stayed down longer than 0.25 s, the longest a tap may take.")
        XCTAssertEqual(GestureMiss.tooFewFingers(touched: 1).message, "Only 1 finger touched: fewer than this gesture uses.")
        XCTAssertEqual(GestureMiss.swipeTooShort(moved: 0.08, needed: 0.12).message, "The fingers moved 8% of the trackpad; a swipe needs 12%.")
        XCTAssertEqual(Loc.$override.withValue("de") { GestureMiss.tapTooLong(limit: 0.25).message },
                       "Die Finger lagen länger als 0,25 s auf – länger, als ein Tippen dauern darf.")
        XCTAssertEqual(Loc.$override.withValue("ru") { GestureMiss.tooManyFingers(touched: 5).message },
                       "Коснулись 5 пальцев: больше, чем нужно для этого жеста.")
        XCTAssertEqual(Loc.$override.withValue("ru") { GestureKind.pinch(fingers: 2).title }, "Сведение или разведение 2 пальцев")
        // A pinch is both directions in every language, as in the gesture's title.
        XCTAssertEqual(Loc.$override.withValue("ru") { GestureMiss.pinchMoved.message },
                       "Пальцы двигались вместе в одном направлении: это смахивание, а не сведение или разведение.")
        XCTAssertEqual(Loc.$override.withValue("de") { GestureKind.pinch(fingers: 3).title }, "Zusammen- oder Auseinanderziehen mit 3 Fingern")
        XCTAssertEqual(Loc.$override.withValue("de") { GestureKind.edgeSlide.title }, "Am Rand streichen")
        XCTAssertEqual(Loc.$override.withValue("fr") { GestureMiss.edgeOutsideStrip(distanceMM: 30.4, stripMM: 12).message },
                       "Le doigt s’est posé à 30\u{a0}mm du bord\u{a0}; un glissement sur un bord commence à 12\u{a0}mm au plus.")
    }
}

/// The touch visualizer's check (#54): it tells what happened to each touch session from the real session's
/// result and its own recognizers, and never decides anything itself.
/// A value that missed a limit is never shown as having reached it (#82): "turned 25°; a rotation needs 25°".
final class MissedValueTests: XCTestCase {
    func testAValueBelowAMinimumNeverShowsAsTheMinimum() {
        XCTAssertEqual(GestureMiss.rotateTooSmall(turned: 24.6, needed: 25).message, "The fingers turned 24°; a rotation needs 25°.")
        XCTAssertEqual(GestureMiss.rotateTooSmall(turned: 24.4, needed: 25).message, "The fingers turned 24°; a rotation needs 25°.")
        XCTAssertEqual(GestureMiss.rotateTooSmall(turned: 12.6, needed: 25).message, "The fingers turned 13°; a rotation needs 25°.", "far from it: as before")
        XCTAssertEqual(GestureMiss.swipeTooShort(moved: 0.1196, needed: 0.12).message, "The fingers moved 11% of the trackpad; a swipe needs 12%.")
        XCTAssertEqual(GestureMiss.pinchTooSmall(change: 0.349, needed: 0.35).message, "The distance between the fingers changed by 34%; a pinch needs 35%.")
        XCTAssertEqual(GestureMiss.holdTooShort(held: 0.5996, needed: 0.6).message, "The fingers rested 0.59 s; a hold needs 0.60 s.")
        XCTAssertEqual(GestureMiss.tipTapNotRested(rested: 0.299, needed: 0.3).message,
                       "The other fingers had rested 0.29 s when this finger landed; a tap beside resting fingers needs 0.30 s of rest first.")
        XCTAssertEqual(GestureMiss.tipTapTooClose(distance: 7.6, needed: 8, inMillimetres: true).message,
                       "The finger tapped 7 mm to the side of the resting fingers; a tap beside them needs at least 8 mm.")
    }

    func testAValueAboveAMaximumNeverShowsAsTheMaximum() {
        XCTAssertEqual(GestureMiss.rotateSpreadChanged(change: 0.3504, limit: 0.35).message,
                       "The distance between the fingers changed by 36%, as in a pinch; a rotation allows 35%.")
        XCTAssertEqual(GestureMiss.rotateSpreadChanged(change: 0.35, limit: 0.35).message,
                       "The distance between the fingers changed by 36%, as in a pinch; a rotation allows 35%.", "fails at the limit itself")
        XCTAssertEqual(GestureMiss.rotateSpreadChanged(change: 0.5, limit: 0.35).message,
                       "The distance between the fingers changed by 50%, as in a pinch; a rotation allows 35%.")
        XCTAssertEqual(GestureMiss.edgeAcross(angle: 30.4, limit: 30).message,
                       "The finger moved 31° away from the edge's direction; an edge slide allows 30°.")
        XCTAssertEqual(GestureMiss.edgeSwipeNotInward(angle: 30.2, limit: 30).message,
                       "The fingers moved 31° away from straight in from the edge; a swipe in from the edge allows 30°.")
        XCTAssertEqual(GestureMiss.edgeOutsideStrip(distanceMM: 12.4, stripMM: 12).message,
                       "The finger landed 13 mm from the edge; an edge slide starts within 12 mm of it.")
        XCTAssertEqual(GestureMiss.edgeSwipeOutsideStrip(distanceMM: 12.4, stripMM: 12).message,
                       "The nearest finger landed 13 mm from an edge a rule uses; a swipe in from the edge starts within 12 mm of it.")
        XCTAssertEqual(GestureMiss.tipTapNotBeside(angle: 45.3, limit: 45).message,
                       "The finger tapped 46° above or below the resting fingers; a tap beside them may be at most 45° off level.")
    }

    func testADeadBandValueShowsInsideItsLimits() {
        let message = { (off: Double) in GestureMiss.swipeBetweenDirections(offStraight: off, straightMax: 20, diagonalMin: 25).message }
        XCTAssertEqual(message(24.6), "The swipe went 24° off straight: between a straight swipe (up to 20°) and a diagonal one (from 25°), so neither counts.")
        XCTAssertEqual(message(20.2), "The swipe went 21° off straight: between a straight swipe (up to 20°) and a diagonal one (from 25°), so neither counts.")
        XCTAssertEqual(message(22.4), "The swipe went 22° off straight: between a straight swipe (up to 20°) and a diagonal one (from 25°), so neither counts.")
        // The limits now: 18° and 20°, one whole number between.
        XCTAssertEqual(GestureMiss.swipeBetweenDirections(offStraight: 19.8, straightMax: 18, diagonalMin: 20).message,
                       "The swipe went 19° off straight: between a straight swipe (up to 18°) and a diagonal one (from 20°), so neither counts.")
    }

    /// A limit with a fraction of its own is printed rounded; the value stays on its own side of what is printed.
    func testALimitWithAFractionIsNeverShownAsReached() {
        XCTAssertEqual(MissedValue.percent(0.253, missing: 0.254, below: true), "24%", "the limit is printed as 25%")
        XCTAssertEqual(MissedValue.percent(0.348, missing: 0.346, below: false), "36%", "the limit is printed as 35%")
        XCTAssertEqual(MissedValue.percent(0.2, missing: 0.35, below: true), "20%")
        XCTAssertEqual(GestureMiss.edgeOutsideStrip(distanceMM: 15.8, stripMM: 15.6).message,
                       "The finger landed 17 mm from the edge; an edge slide starts within 16 mm of it.")
        XCTAssertEqual(GestureMiss.tipTapTooClose(distance: 6.2, needed: 6.4, inMillimetres: true).message,
                       "The finger tapped 5 mm to the side of the resting fingers; a tap beside them needs at least 6 mm.")
        // Every pair on a fine grid, as the texts print it (`%.0f` and `%.2f` round halves to even).
        for decimals in [0, 2] {
            let unit = pow(10, -Double(decimals))
            for l in 8...120 {
                for v in 1...160 where v != l {
                    let limit = Double(l) / 4 * unit, value = Double(v) / 4 * unit
                    guard value != limit else { continue }
                    let shown = MissedValue.shown(value, missing: limit, below: value < limit, decimals: decimals)
                    let a = Double(String(format: "%.\(decimals)f", shown))!, b = Double(String(format: "%.\(decimals)f", limit))!
                    XCTAssertTrue(value < limit ? a < b : a > b, "\(value) beside \(limit): \(a), \(b)")
                }
            }
        }
    }

    func testAValueThatIsNoNumberDoesNotCrash() {
        for value in [Double.nan, .infinity, -.infinity] {
            XCTAssertFalse(MissedValue.percent(value, missing: 0.35, below: true).isEmpty)
            XCTAssertFalse(GestureMiss.rotateSpreadChanged(change: value, limit: 0.35).message.isEmpty)
            XCTAssertFalse(GestureMiss.swipeBetweenDirections(offStraight: value, straightMax: 18, diagonalMin: 20).message.isEmpty)
        }
    }
}

final class TouchDiagnosticsTests: XCTestCase {
    private let settings = GestureSettings()

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame],
                     real: [Int: TouchDiagnostics.Real] = [:]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for (i, frame) in frames.enumerated() {
            last = diagnostics.observe(frame, real: real[i] ?? .none)
        }
        return last
    }

    func testAGestureWithoutARuleIsRecognizedByTheCheckWithItsQuarter() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadTap(fingers: 4)], settings: settings)
        let update = run(diagnostics, [frame(0, row(3)), frame(0.05, row(3)), frame(0.1, [])])
        XCTAssertEqual(update?.latest?.verdict, .unarmed(.trackpadTap(fingers: 3, zone: .bottomLeft), nil))
        XCTAssertEqual(update?.latest?.session, 1)
        XCTAssertEqual(update?.fingers, 3)
        XCTAssertEqual(update?.touching, false)
    }

    func testWhatTheRealSessionFiredWinsAtOnce() {
        let diagnostics = TouchDiagnostics(settings: settings)
        let swipe = Trigger.trackpadSwipe(fingers: 4, direction: .right)
        // The real session fires mid-movement: the verdict is there while the fingers are still down.
        let mid = run(diagnostics, [frame(0, row(4)), frame(0.05, row(4, dx: 0.2))],
                      real: [1: TouchDiagnostics.Real(fired: (swipe, .ran(rule: "Next tab")))])
        XCTAssertEqual(mid?.touching, true)
        XCTAssertEqual(mid?.latest?.verdict, .handled(swipe, .ran(rule: "Next tab")))
        let end = diagnostics.observe(frame(0.1, []), real: .none)
        XCTAssertEqual(end.latest?.verdict, .handled(swipe, .ran(rule: "Next tab")))
        XCTAssertTrue(end.latest?.verdict.ran == true)
    }

    /// #129: a tap of the touch before, that waited for a second one, is not held against the touch under way.
    func testATapThatWaitedIsNotBlamedOnTheNextTouch() {
        let tap = Trigger.trackpadTap(fingers: 2)
        let rules = [Rule(name: "s", trigger: tap, onlyInApps: ["other.app"], actions: [.hideFrontApp]),
                     Rule(name: "d", trigger: .trackpadDoubleTap(fingers: 2), actions: [.hideFrontApp])]
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: Set(rules.map(\.trigger)), settings: settings)
        var real = TouchDiagnostics.Real()
        real.rules = TouchRules(index: RuleIndex(rules: rules, excludedApps: []),
                                context: RuleContext(frontBundleID: "test.front", variables: VariableValues()))
        // Frames that say what a tap needs: each finger's state and that the button is up.
        func live(_ t: Double, _ points: [(Double, Double)]) -> TouchFrame {
            var f = frame(t, points)
            f.touches = f.touches.map { var p = $0; p.phase = .touching; return p }
            f.pressed = false
            return f
        }
        for f in [live(0, row(2)), live(0.05, row(2)), live(0.1, [])] { _ = diagnostics.observe(f, real: real) }
        var last: TouchVisualizerUpdate?
        for f in [live(2, row(1)), live(2.05, row(1, x: 0.5)), live(2.1, row(1, x: 0.7)), live(2.15, [])] {
            last = diagnostics.observe(f, real: real)
        }
        XCTAssertNotEqual(last?.latest?.verdict, .handled(tap, .onlyInOtherApps))
    }

    func testARefusedSlideSaysWhy() {
        let diagnostics = TouchDiagnostics(settings: settings)
        let edge = Trigger.trackpadEdgeSlide(edge: .right)
        let frames = [frame(0, [(0.99, 0.2)]), frame(0.02, [(0.99, 0.3)]), frame(0.04, [(0.99, 0.4)]), frame(0.06, [])]
        let update = run(diagnostics, frames, real: [1: TouchDiagnostics.Real(refused: (edge, .paused))])
        XCTAssertEqual(update?.latest?.verdict, .handled(edge, .paused))
    }

    func testNothingRecognizedGivesTheReasonsOfGesturesWithThatManyFingersRulesFirst() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadSwipe(fingers: 4, direction: .down)], settings: settings)
        // Four fingers move a little and lift: too far for a tap, too short for a swipe, no pinch.
        let update = run(diagnostics, [frame(0, row(4)), frame(0.1, row(4, dx: 0.06)), frame(0.2, [])])
        guard case .nothing(let fingers, let misses)? = update?.latest?.verdict else {
            return XCTFail("\(String(describing: update?.latest))")
        }
        XCTAssertEqual(fingers, 4)
        XCTAssertEqual(misses.map(\.kind), [.swipe(fingers: 4), .tap(fingers: 4), .pinch(fingers: 4)],
                       "the gesture with a rule first, then taps, swipes, pinches; other finger counts left out")
        XCTAssertEqual(misses[1].miss, .tapMoved(limit: 0.04))
        guard case .swipeTooShort(let moved, _) = misses[0].miss else { return XCTFail("\(misses[0])") }
        XCTAssertEqual(moved, 0.06, accuracy: 1e-9)
        XCTAssertEqual(update?.latest?.verdict.headline, "Nothing recognized with 4 fingers.")
        XCTAssertEqual(update?.latest?.verdict.misses.first?.kind.title, "4-finger swipe")
        XCTAssertEqual(update?.latest?.verdict.misses.first?.miss.message, "The fingers moved 6% of the trackpad; a swipe needs 12%.")
    }

    /// Ordinary pointing gets no verdict: moving the pointer to a button must not push away the explanation
    /// the user just got (#54).
    func testOrdinaryPointingGetsNoVerdict() {
        let diagnostics = TouchDiagnostics(settings: settings)
        _ = run(diagnostics, [frame(0, row(3)), frame(0.1, [])])
        // Size unknown: any landing outside the strip is pointing.
        let update = run(diagnostics, [frame(1, [(0.5, 0.5)]), frame(1.1, [(0.6, 0.5)]), frame(1.2, [])])
        XCTAssertEqual(update?.session, 2)
        XCTAssertEqual(update?.latest?.session, 1, "the 3-finger tap is still the latest verdict")

        let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)
        let sized = TouchDiagnostics(settings: settings)
        sized.setDevices([trackpad])
        // 0.2 × 160 = 32 mm from the edge, more than twice the 12 mm strip: pointing.
        let far = run(sized, [frame(0, [(0.2, 0.5)], device: 7), frame(0.1, [], device: 7)])
        XCTAssertNil(far?.latest)
        // 0.12 × 160 = 19.2 mm: near the strip, so the user hears why no slide began.
        let near = run(sized, [frame(1, [(0.12, 0.5)], device: 7), frame(1.1, [], device: 7)])
        XCTAssertEqual(near?.latest?.verdict.headline, "Nothing recognized: the finger did not start an edge slide.")
        // In the strip, too slow: a verdict as well.
        let slow = run(sized, [frame(2, [(0.99, 0.5)], device: 7), frame(3, [(0.99, 0.5)], device: 7), frame(3.1, [], device: 7)])
        XCTAssertEqual(slow?.latest?.verdict.misses.first?.miss, .edgeTooSlow(limit: 0.8))
    }

    func testWhatCountsAsOrdinaryPointing() {
        func edge(_ distance: Double?, _ strip: Double?) -> [RecognizerMiss] {
            [RecognizerMiss(kind: .edgeSlide, miss: .edgeOutsideStrip(distanceMM: distance, stripMM: strip))]
        }
        XCTAssertTrue(TouchDiagnostics.isOrdinaryPointing(fingers: 1, misses: edge(nil, nil)))
        XCTAssertTrue(TouchDiagnostics.isOrdinaryPointing(fingers: 1, misses: edge(24.1, 12)))
        XCTAssertFalse(TouchDiagnostics.isOrdinaryPointing(fingers: 1, misses: edge(24, 12)), "twice the strip is still near")
        XCTAssertFalse(TouchDiagnostics.isOrdinaryPointing(fingers: 1, misses: [RecognizerMiss(kind: .edgeSlide, miss: .edgeLiftedEarly)]))
        XCTAssertFalse(TouchDiagnostics.isOrdinaryPointing(fingers: 2, misses: edge(nil, nil)), "two fingers scroll: shown")
    }

    func testTheLatestVerdictStaysUntilTheNextIsDecided() {
        let diagnostics = TouchDiagnostics(settings: settings)
        _ = run(diagnostics, [frame(0, row(3)), frame(0.1, [])])
        let next = diagnostics.observe(frame(1, row(4)), real: .none)
        XCTAssertEqual(next.session, 2)
        XCTAssertEqual(next.latest?.session, 1, "the new touch is undecided: the last verdict is still shown")
        XCTAssertEqual(next.latest?.verdict.trigger, .trackpadTap(fingers: 3, zone: .bottomLeft))
    }

    func testDevicesHaveSessionsOfTheirOwn() {
        let diagnostics = TouchDiagnostics(settings: settings)
        let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)
        diagnostics.setDevices([trackpad])
        let update = diagnostics.observe(frame(0, [(0.12, 0.5)], device: 7), real: .none)
        XCTAssertEqual(update.device, trackpad)
        let lift = diagnostics.observe(frame(0.1, [], device: 7), real: .none)
        guard case .nothing(_, let misses)? = lift.latest?.verdict,
              case .edgeOutsideStrip(let distance?, _)? = misses.first?.miss else { return XCTFail("\(String(describing: lift.latest))") }
        XCTAssertEqual(distance, 19.2, accuracy: 1e-9, "millimetres of the device's own size")
    }

    func testChangedSettingsMidTouchGiveNoStaleReasons() {
        let diagnostics = TouchDiagnostics(settings: settings)
        _ = diagnostics.observe(frame(0, row(4)), real: .none)
        var other = settings
        other.tapMaxDuration = 0.4
        diagnostics.configure(realTriggers: [], settings: other)
        let update = run(diagnostics, [frame(0.1, row(4, dx: 0.06)), frame(0.2, [])])
        XCTAssertEqual(update?.latest?.verdict, .nothing(fingers: 4, misses: []))
    }

    func testRelevantMisses() {
        let misses = [RecognizerMiss(kind: .tap(fingers: 3), miss: .tooFewFingers(touched: 2)),
                      RecognizerMiss(kind: .pinch(fingers: 2), miss: .pinchMoved),
                      RecognizerMiss(kind: .tap(fingers: 2), miss: .tapMoved(limit: 0.04)),
                      RecognizerMiss(kind: .edgeSlide, miss: .edgeNotAlone(fingers: 2))]
        XCTAssertEqual(TouchDiagnostics.relevantMisses(misses, fingers: 2, armed: [.pinch(fingers: 2)]).map(\.kind),
                       [.pinch(fingers: 2), .tap(fingers: 2)])
        // Six fingers: no gesture has that many; the rules' gestures say why.
        XCTAssertEqual(TouchDiagnostics.relevantMisses(misses, fingers: 6, armed: [.tap(fingers: 3)]).map(\.kind), [.tap(fingers: 3)])
        XCTAssertEqual(TouchDiagnostics.relevantMisses(misses, fingers: 6, armed: []), [])
    }

    /// Every fixture with an expected gesture comes out of the check as that gesture, the quarter of a tap
    /// within the part it expects; no fixture makes the check fail.
    func testTheCheckAgreesWithEveryFixture() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
        XCTAssertGreaterThan(files.count, 20)
        for file in files {
            let recording = try TouchRecording.decode(String(contentsOf: file, encoding: .utf8))
            let diagnostics = TouchDiagnostics(settings: settings)
            // A rotation, a hold or a diagonal is told apart only for a rule that has one (the check arms those the
            // real session has): the fixture's own gesture, as a rule for it.
            diagnostics.configure(realTriggers: recording.header.expected.map { [$0] } ?? [], settings: settings)
            diagnostics.setDevices(recording.header.devices ?? [])
            var frames = recording.frames
            if let last = frames.last, !last.touches.isEmpty {
                frames.append(TouchFrame(timestamp: last.timestamp + 0.01, touches: [], device: last.device))
            }
            let update = run(diagnostics, frames)
            // Noise may be ordinary pointing, which has no verdict.
            guard let expected = recording.header.expected else { continue }
            let verdict = try XCTUnwrap(update?.latest?.verdict, file.lastPathComponent)
            guard case .unarmed(let found, nil) = verdict else { XCTFail("\(file.lastPathComponent): \(verdict)"); continue }
            var chain: [Trigger] = []
            var next: Trigger? = found
            while let current = next { chain.append(current); next = current.lessSpecific }
            XCTAssertTrue(chain.contains(expected), "\(file.lastPathComponent): \(found) is not \(expected)")
        }
    }
}

/// Why a gesture only the check recognized has no rule (#54).
final class UnarmedReasonTests: XCTestCase {
    private let tap = Trigger.trackpadTap(fingers: 4, zone: .topLeft)

    func testReasons() {
        let off = Rule(name: "Quit", enabled: false, trigger: .trackpadTap(fingers: 4, zone: .upper), actions: [.quitFrontApp])
        let waiting = Rule(name: "Script", trigger: .trackpadTap(fingers: 4), actions: [.runShell(command: "true")])
        let on = Rule(name: "Hide", trigger: .trackpadTap(fingers: 4), actions: [.hideFrontApp])
        let other = Rule(name: "Other", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])

        XCTAssertEqual(UnarmedReason.explain(tap, rules: [other], allowed: { _ in true }), .noRule)
        XCTAssertEqual(UnarmedReason.explain(tap, rules: [other, off], allowed: { _ in true }), .ruleOff(rule: "Quit"),
                       "the rule of the part counts for a tap in its quarter")
        XCTAssertEqual(UnarmedReason.explain(tap, rules: [off, waiting], allowed: { $0.name != "Script" }),
                       .waitsForApproval(rule: "Script"), "waiting is said before off: approving it makes it work")
        XCTAssertEqual(UnarmedReason.explain(tap, rules: [off, waiting, on], allowed: { $0.name != "Script" }),
                       .notTaken(rule: "Hide"))
    }

    func testHeadlines() {
        XCTAssertEqual(TouchVerdict.unarmed(tap, .ruleOff(rule: "Quit")).headline,
                       "4-finger tap on the top left quarter: recognized, but the rule “Quit” is off.")
        XCTAssertEqual(TouchVerdict.unarmed(tap, nil).headline, "4-finger tap on the top left quarter: recognized, but no rule uses it.")
        XCTAssertEqual(TouchVerdict.handled(.trackpadTap(fingers: 4), .ran(rule: "Quit")).headline, "4-finger tap: the rule “Quit” ran.")
        XCTAssertEqual(TouchVerdict.handled(.trackpadEdgeSlide(edge: .left), .paused).headline,
                       "Slide along the left edge: recognized, but Dexterity is paused, so no rule ran.")
        XCTAssertEqual(Loc.$override.withValue("ru") { TouchVerdict.handled(.trackpadTap(fingers: 4), .ran(rule: "Выход")).headline },
                       "Касание 4 пальцами: сработало правило «Выход».")
        XCTAssertEqual(Loc.$override.withValue("de") { TouchVerdict.nothing(fingers: 1, misses: []).headline },
                       "Nichts erkannt: Der Finger hat kein Streichen am Rand begonnen.")
        XCTAssertEqual(TouchVerdict.nothing(fingers: 4, misses: []).misses, [])
        XCTAssertEqual(TouchVerdict.handled(.trackpadTap(fingers: 4), .noRule).misses, [])
    }

    /// `RuleIndex.unmatched` says why `match` found nothing, as `match` decides it.
    func testWhyAnIndexMatchedNothing() {
        let onlyMail = Rule(name: "Mail", trigger: .trackpadTap(fingers: 4, zone: .upper), onlyInApps: ["com.apple.mail"], actions: [.hideFrontApp])
        let index = RuleIndex(rules: [onlyMail], excludedApps: ["com.apple.Terminal"])
        let tap = Trigger.trackpadTap(fingers: 4, zone: .topLeft)
        XCTAssertNil(index.match(tap, in: .front("com.apple.Safari")))
        XCTAssertEqual(index.unmatched(tap, in: .front("com.apple.Safari")), .onlyInOtherApps)
        XCTAssertEqual(index.unmatched(tap, in: .front("com.apple.Terminal")), .appExcluded)
        XCTAssertEqual(index.unmatched(.trackpadTap(fingers: 4, zone: .bottomLeft), in: .front("com.apple.Safari")), .noRule)
    }
}

/// The drawing's geometry (#54): the surface's proportions, zone lines and edge strips at their real size,
/// all from the recognizers' own values.
final class TouchSurfaceTests: XCTestCase {
    func testProportionsAndStripsComeFromTheDevice() {
        let device = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
        let surface = TouchSurface(device: device, settings: GestureSettings())
        XCTAssertTrue(surface.sizeKnown)
        XCTAssertEqual(surface.aspectRatio, 160 / 115, accuracy: 1e-12)
        XCTAssertEqual(surface.edgeStrip, 12 / 160, accuracy: 1e-12, "EdgeSlideSettings' 12 mm")
        XCTAssertEqual(surface.edgeStripMM ?? 0, 12, accuracy: 1e-9)
        XCTAssertEqual(surface.edgeStrips.map(\.x), [0, 1 - 12.0 / 160])
        XCTAssertEqual(surface.partLine.from.y, TapZone.splitY)
        XCTAssertEqual(surface.quarterLine.from.x, TapZone.splitX)

        let unknown = TouchSurface(device: TouchDevice(id: 2, kind: .unknown), settings: GestureSettings())
        XCTAssertFalse(unknown.sizeKnown)
        XCTAssertNil(unknown.edgeStripMM)
        XCTAssertEqual(unknown.edgeStrip, EdgeSlideSettings().stripWidthFallback)
        XCTAssertEqual(unknown.aspectRatio, TouchSurface.fallbackSize.width / TouchSurface.fallbackSize.height)
    }

    func testFingersAreWhereTheZonesCountThem() {
        var settings = GestureSettings()
        let point = TouchPoint(id: 1, x: 0.2, y: 0.9)
        XCTAssertEqual(TouchSurface(device: nil, settings: settings).position(of: point), .init(x: 0.2, y: 0.9))
        settings.invertY = true
        XCTAssertEqual(TouchSurface(device: nil, settings: settings).position(of: point).y, 0.1, accuracy: 1e-12)
    }

    func testFingerSize() {
        let surface = TouchSurface(device: TouchDevice(id: 1, kind: .magicTrackpad, width: 100, height: 70), settings: GestureSettings())
        XCTAssertEqual(surface.radius(of: TouchPoint(id: 1, x: 0, y: 0)), 0.06, accuracy: 1e-12, "6 mm without a size")
        XCTAssertEqual(surface.radius(of: TouchPoint(id: 1, x: 0, y: 0, size: 0)), 0.04, accuracy: 1e-12)
        XCTAssertEqual(surface.radius(of: TouchPoint(id: 1, x: 0, y: 0, size: 9)), 0.10, accuracy: 1e-12, "at most 10 mm")
    }

    func testFittingIntoAView() {
        let surface = TouchSurface(device: TouchDevice(id: 1, kind: .magicTrackpad, width: 200, height: 100), settings: GestureSettings())
        let wide = surface.fitted(in: .init(x: 0, y: 0, width: 400, height: 100))
        XCTAssertEqual(wide, .init(x: 100, y: 0, width: 200, height: 100))
        let tall = surface.fitted(in: .init(x: 10, y: 10, width: 100, height: 400))
        XCTAssertEqual(tall, .init(x: 10, y: 185, width: 100, height: 50))
        XCTAssertEqual(surface.fitted(in: .init(x: 0, y: 0, width: 0, height: 10)).width, 0)
        // The surface's y grows up, the view's down.
        XCTAssertEqual(TouchSurface.viewPoint(.init(x: 0.25, y: 1), in: wide), .init(x: 150, y: 0))
        XCTAssertEqual(TouchSurface.viewPoint(.init(x: 1, y: 0), in: wide), .init(x: 300, y: 100))
    }

    func testTrail() {
        let surface = TouchSurface(device: nil, settings: GestureSettings())
        var trail = TouchTrail(length: 3)
        func update(_ session: Int, _ x: Double) -> TouchVisualizerUpdate {
            TouchVisualizerUpdate(frame: frame(0, [(x, 0.5)]), device: nil, session: session, touching: true, fingers: 1, latest: nil)
        }
        for x in [0.1, 0.2, 0.3, 0.4] { trail.add(update(1, x), on: surface) }
        XCTAssertEqual(trail.paths[1]?.map(\.x), [0.2, 0.3, 0.4], "only the newest positions")
        trail.add(update(2, 0.9), on: surface)
        XCTAssertEqual(trail.paths[1]?.map(\.x), [0.9], "a new session starts over")
        var none = TouchTrail(length: 0)
        none.add(update(1, 0.1), on: surface)
        XCTAssertTrue(none.paths.isEmpty, "no trail (Reduce Motion)")
    }
}

/// Coalescing to the newest (#54): one delivery pending at most, at the screen's pace.
final class LatestValueMailboxTests: XCTestCase {
    func testOnlyTheNewestIsDeliveredAndOneDeliveryIsPending() {
        let mailbox = LatestValueMailbox<Int>()
        XCTAssertTrue(mailbox.post(1), "nothing pending: schedule")
        XCTAssertFalse(mailbox.post(2))
        XCTAssertFalse(mailbox.post(3))
        XCTAssertEqual(mailbox.take(now: 10), 3)
        XCTAssertNil(mailbox.take(now: 10), "handed out once")
        XCTAssertTrue(mailbox.post(4), "after a delivery the next post schedules again")
        mailbox.clear()
        XCTAssertNil(mailbox.take(now: 11), "closed: what waited is gone")
    }

    func testPace() {
        let mailbox = LatestValueMailbox<Int>()
        XCTAssertEqual(mailbox.delay(now: 5, interval: 0.016), 0, "the first one goes at once")
        _ = mailbox.take(now: 10)
        XCTAssertEqual(mailbox.delay(now: 10.006, interval: 0.016), 0.010, accuracy: 1e-9)
        XCTAssertEqual(mailbox.delay(now: 10.5, interval: 0.016), 0)
        XCTAssertEqual(mailbox.delay(now: 9, interval: 0.016), 0.016, accuracy: 1e-9, "a clock that went back waits one interval at most")
    }

    func testManyThreadsPostingStillDeliverTheNewest() {
        let mailbox = LatestValueMailbox<Int>()
        let scheduled = Atomic(0)
        DispatchQueue.concurrentPerform(iterations: 1000) { i in
            if mailbox.post(i) { scheduled.set(scheduled.value + 1) }
        }
        XCTAssertEqual(scheduled.value, 1)
        XCTAssertNotNil(mailbox.take(now: 0))
    }
}

private final class Atomic<Value>: @unchecked Sendable {
    private var stored: Value
    private let lock = NSLock()
    init(_ value: Value) { stored = value }
    var value: Value { lock.lock(); defer { lock.unlock() }; return stored }
    func set(_ value: Value) { lock.lock(); stored = value; lock.unlock() }
}

/// Recording names (#54): safe for a file name, close to the fixture names.
final class TouchRecordingLabelTests: XCTestCase {
    func testSlug() {
        XCTAssertEqual(TouchRecordingLabel.slug("edge-left-up"), "edge-left-up")
        XCTAssertEqual(TouchRecordingLabel.slug("  Edge Left ↑ up! "), "edge-left-up")
        XCTAssertEqual(TouchRecordingLabel.slug("../../etc/passwd"), "etc-passwd")
        XCTAssertEqual(TouchRecordingLabel.slug("Касание"), nil, "only ASCII letters and digits")
        XCTAssertEqual(TouchRecordingLabel.slug("tap4 / upper"), "tap4-upper")
        XCTAssertNil(TouchRecordingLabel.slug(nil))
        XCTAssertNil(TouchRecordingLabel.slug(" -- "))
        XCTAssertEqual(TouchRecordingLabel.slug(String(repeating: "a", count: 100))?.count, TouchRecordingLabel.maxLength)
        XCTAssertFalse(TouchRecordingLabel.slug(String(repeating: "ab-", count: 40))?.hasSuffix("-") ?? true)
        for name in TouchRecordingLabel.suggestions {
            XCTAssertEqual(TouchRecordingLabel.slug(name), name, "suggestions are slugs already")
        }
    }

    func testSuggestionsFollowWhatWasTyped() {
        XCTAssertEqual(TouchRecordingLabel.suggestions(for: ""), TouchRecordingLabel.suggestions)
        XCTAssertEqual(Array(TouchRecordingLabel.suggestions(for: "edge-r").prefix(2)), ["edge-right-up", "edge-right-down"])
        // Every suggestion stays in the list: after recording one, the next is one click away (#54).
        for typed in ["edge-r", "edge-left-up", "my-bug", "Касание"] {
            XCTAssertEqual(Set(TouchRecordingLabel.suggestions(for: typed)), Set(TouchRecordingLabel.suggestions), typed)
            XCTAssertEqual(TouchRecordingLabel.suggestions(for: typed).count, TouchRecordingLabel.suggestions.count, typed)
        }
        XCTAssertEqual(TouchRecordingLabel.suggestions(for: "edge-left-up").first, "edge-left-up")
        XCTAssertEqual(Array(TouchRecordingLabel.suggestions(for: "edge").prefix(4)),
                       ["edge-left-up", "edge-left-down", "edge-right-up", "edge-right-down"])
        XCTAssertTrue(TouchRecordingLabel.suggestions(for: "edge").contains("point-to-edge"), "contains, after the ones that start with it")
    }
}

/// The sentences the window shows instead of touches (#54).
final class TouchVisualizerNoticeTests: XCTestCase {
    func testNotices() {
        XCTAssertEqual(TouchVisualizerNotice.current(moduleEnabled: false, moduleRunning: false, devices: 0, paused: true),
                       [.moduleOff, .paused])
        XCTAssertEqual(TouchVisualizerNotice.current(moduleEnabled: true, moduleRunning: false, devices: 1, paused: false),
                       [.moduleNotRunning])
        XCTAssertEqual(TouchVisualizerNotice.current(moduleEnabled: true, moduleRunning: true, devices: 0, paused: false), [.noDevice])
        XCTAssertEqual(TouchVisualizerNotice.current(moduleEnabled: true, moduleRunning: true, devices: 2, paused: false), [])
        XCTAssertFalse(TouchVisualizerNotice.paused.hidesTouches, "recording with Pause on still shows the touches")
        XCTAssertTrue(TouchVisualizerNotice.noDevice.hidesTouches)
    }

    func testDevicesAreNamedByKindNeverByName() {
        let device = TouchDevice(id: 3, kind: .magicTrackpad, width: 160, height: 115)
        XCTAssertEqual(device.title(numbered: false), "Magic Trackpad")
        XCTAssertEqual(device.title(numbered: true), "Magic Trackpad (device 3)")
        XCTAssertEqual(Loc.$override.withValue("uk") { TouchDevice(id: 1, kind: .builtInTrackpad).title(numbered: true) },
                       "Вбудований трекпед (пристрій 1)")
    }
}

/// Review fixes of #54: one number per touch, one verdict per session, the rules explain "no rule", a gone
/// device leaves no fingers behind, the history lists each session once.
final class TouchDiagnosticsSessionTests: XCTestCase {
    private let settings = GestureSettings()

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame],
                     real: [Int: TouchDiagnostics.Real] = [:]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for (i, frame) in frames.enumerated() { last = diagnostics.observe(frame, real: real[i] ?? .none) }
        return last
    }

    func testNumbersGoOnFromTheCheckBefore() {
        let first = TouchDiagnostics(settings: settings)
        _ = run(first, [frame(0, row(3)), frame(0.1, []), frame(1, row(3)), frame(1.1, [])])
        XCTAssertEqual(first.sessionCount, 2)
        // After sleep or a module restart the module makes a new check, going on from the old one's count.
        let next = TouchDiagnostics(settings: settings, sessionsBefore: first.sessionCount)
        let update = run(next, [frame(5, row(4)), frame(5.1, [])])
        XCTAssertEqual(update?.session, 3)
        XCTAssertEqual(update?.latest?.session, 3)
    }

    /// A tap fires for every zone once a rule uses its finger count; "no rule" is then for the rules to
    /// explain (the rule of that zone may be off or wait), with the quarter the check saw.
    func testNoRuleIsLeftToTheRulesWithTheQuarter() {
        let diagnostics = TouchDiagnostics(settings: settings)
        let lower = Trigger.trackpadTap(fingers: 4, zone: .lower)
        let update = run(diagnostics, [frame(0, row(4)), frame(0.05, row(4)), frame(0.1, [])],
                         real: [2: TouchDiagnostics.Real(fired: (lower, .noRule))])
        XCTAssertEqual(update?.latest?.verdict, .unarmed(.trackpadTap(fingers: 4, zone: .bottomLeft), nil))

        // Other outcomes keep their place: an excluded app, Pause, rules only in other apps.
        for outcome in [FireOutcome.appExcluded, .paused, .onlyInOtherApps] {
            let other = TouchDiagnostics(settings: settings)
            let result = run(other, [frame(0, row(4)), frame(0.05, row(4)), frame(0.1, [])],
                             real: [2: TouchDiagnostics.Real(fired: (lower, outcome))])
            XCTAssertEqual(result?.latest?.verdict, .handled(lower, outcome))
        }

        // A slide with no rule: nothing more specific to find.
        let edge = Trigger.trackpadEdgeSlide(edge: .right)
        let slide = run(TouchDiagnostics(settings: settings), [frame(0, [(0.99, 0.2)]), frame(0.02, [(0.99, 0.3)])],
                        real: [1: TouchDiagnostics.Real(fired: (edge, .noRule))])
        XCTAssertEqual(slide?.latest?.verdict, .unarmed(edge, nil))
    }

    /// With two devices, a slide still under way on one must not take the top back from a tap on the other.
    func testASessionIsPublishedOnce() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.setDevices([TouchDevice(id: 1, kind: .builtInTrackpad), TouchDevice(id: 2, kind: .magicTrackpad)])
        let edge = Trigger.trackpadEdgeSlide(edge: .right)
        _ = diagnostics.observe(frame(0, [(0.99, 0.2)], device: 1), real: TouchDiagnostics.Real(fired: (edge, .ran(rule: "Volume"))))
        _ = diagnostics.observe(frame(0.1, row(3), device: 2, firstID: 10), real: .none)
        let tap = diagnostics.observe(frame(0.2, [], device: 2), real: .none)
        XCTAssertEqual(tap.latest?.session, 2)
        let slideGoesOn = diagnostics.observe(frame(0.3, [(0.99, 0.4)], device: 1), real: .none)
        XCTAssertEqual(slideGoesOn.latest?.session, 2, "the slide's verdict was published at its start, once")
        let slideEnds = diagnostics.observe(frame(0.4, [], device: 1), real: .none)
        XCTAssertEqual(slideEnds.latest?.session, 2)
    }

    func testAGoneDeviceLeavesNoFingers() throws {
        let diagnostics = TouchDiagnostics(settings: settings)
        let one = TouchDevice(id: 1, kind: .magicTrackpad), two = TouchDevice(id: 2, kind: .builtInTrackpad)
        XCTAssertNil(diagnostics.setDevices([one, two]), "nothing was touched")
        _ = run(diagnostics, [frame(0, row(3), device: 1), frame(0.1, [], device: 1)])
        _ = diagnostics.observe(frame(1, row(2), device: 1), real: .none)
        XCTAssertNil(diagnostics.setDevices([one]), "the gone device was never touched")
        let cleared = try XCTUnwrap(diagnostics.setDevices([two]), "fingers were down on the gone device")
        XCTAssertTrue(cleared.frame.touches.isEmpty)
        XCTAssertNil(cleared.device)
        XCTAssertFalse(cleared.touching)
        XCTAssertEqual(cleared.latest?.session, 1, "the verdicts stay")
        // Back again: a fresh session.
        diagnostics.setDevices([one, two])
        XCTAssertEqual(diagnostics.observe(frame(2, row(2), device: 1), real: .none).session, 3)
    }

    /// A trackpad nobody touches any more goes to sleep: the fingers on the other one stay on the screen.
    func testAnIdleDeviceThatGoesClearsNothing() {
        let diagnostics = TouchDiagnostics(settings: settings)
        let one = TouchDevice(id: 1, kind: .magicTrackpad), two = TouchDevice(id: 2, kind: .builtInTrackpad)
        diagnostics.setDevices([one, two])
        _ = run(diagnostics, [frame(0, row(3), device: 1), frame(0.1, [], device: 1)])
        _ = diagnostics.observe(frame(1, row(2), device: 2), real: .none)
        XCTAssertNil(diagnostics.setDevices([two]))
    }
}

final class TouchVerdictHistoryTests: XCTestCase {
    private func entry(_ session: Int, _ verdict: TouchVerdict) -> SessionVerdict {
        SessionVerdict(session: session, fingers: 1, verdict: verdict)
    }
    private let tap = TouchVerdict.unarmed(.trackpadTap(fingers: 3, zone: .bottomLeft), nil)
    private let scroll = TouchVerdict.nothing(fingers: 2, misses: [])

    func testOneEntryPerSessionNewestFirst() {
        var history = TouchVerdictHistory(length: 3)
        XCTAssertTrue(history.add(entry(1, tap)))
        XCTAssertFalse(history.add(entry(1, tap)), "the same again: nothing to announce")
        XCTAssertTrue(history.add(entry(2, .handled(.trackpadTap(fingers: 4), .ran(rule: "R")))))
        XCTAssertTrue(history.add(entry(1, .unarmed(.trackpadTap(fingers: 3, zone: .bottomLeft), .ruleOff(rule: "X")))))
        XCTAssertEqual(history.entries.map(\.session), [2, 1], "a session decided again stays where it is")
        history.add(entry(3, tap))
        history.add(entry(4, tap))
        XCTAssertEqual(history.entries.map(\.session), [4, 3, 2])
        XCTAssertEqual(Set(history.entries.map(\.session)).count, history.entries.count)
        history.clear()
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testScrollingIsReplacedByTheNextVerdict() {
        XCTAssertTrue(scroll.isPassing)
        XCTAssertFalse(TouchVerdict.nothing(fingers: 3, misses: []).isPassing)
        XCTAssertFalse(tap.isPassing)
        var history = TouchVerdictHistory()
        history.add(entry(1, tap))
        history.add(entry(2, scroll))
        XCTAssertEqual(history.entries.map(\.session), [2, 1], "scrolling may be the top row")
        history.add(entry(3, scroll))
        history.add(entry(4, .handled(.trackpadTap(fingers: 4), .paused)))
        XCTAssertEqual(history.entries.map(\.session), [4, 1], "and the next verdict takes its place")
    }
}
