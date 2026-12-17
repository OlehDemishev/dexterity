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
        XCTAssertEqual(RecognizerMiss(kind: .swipe(fingers: 4), miss: .swipeTooShort(moved: 0.08, needed: 0.12)).message,
                       "4-finger swipe: The fingers moved 8% of the trackpad; a swipe needs 12%.")
        XCTAssertEqual(Loc.$override.withValue("de") { GestureMiss.tapTooLong(limit: 0.25).message },
                       "Die Finger lagen länger als 0,25 s auf – länger, als ein Tippen dauern darf.")
        XCTAssertEqual(Loc.$override.withValue("ru") { GestureMiss.tooManyFingers(touched: 5).message },
                       "Коснулись 5 пальцев: больше, чем нужно для этого жеста.")
        XCTAssertEqual(Loc.$override.withValue("ru") { GestureKind.pinch(fingers: 2).title }, "Сведение или разведение 2 пальцев")
        XCTAssertEqual(Loc.$override.withValue("de") { GestureKind.edgeSlide.title }, "Am Rand streichen")
        XCTAssertEqual(Loc.$override.withValue("fr") { GestureMiss.edgeOutsideStrip(distanceMM: 30.4, stripMM: 12).message },
                       "Le doigt s’est posé à 30\u{a0}mm du bord\u{a0}; un glissement sur un bord commence à 12\u{a0}mm au plus.")
    }
}

/// The touch visualizer's check (#54): it tells what happened to each touch session from the real session's
/// result and its own recognizers, and never decides anything itself.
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
        XCTAssertEqual(update?.latest?.verdict.details.first,
                       "4-finger swipe: The fingers moved 6% of the trackpad; a swipe needs 12%.")
    }

    func testOneFingerInTheMiddleIsPointing() {
        let diagnostics = TouchDiagnostics(settings: settings)
        let update = run(diagnostics, [frame(0, [(0.5, 0.5)]), frame(0.1, [(0.6, 0.5)]), frame(0.2, [])])
        XCTAssertEqual(update?.latest?.verdict,
                       .nothing(fingers: 1, misses: [RecognizerMiss(kind: .edgeSlide, miss: .edgeOutsideStrip(distanceMM: nil, stripMM: nil))]))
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
        let update = diagnostics.observe(frame(0, [(0.5, 0.5)], device: 7), real: .none)
        XCTAssertEqual(update.device, trackpad)
        let lift = diagnostics.observe(frame(0.1, [], device: 7), real: .none)
        guard case .nothing(_, let misses)? = lift.latest?.verdict,
              case .edgeOutsideStrip(let distance?, _)? = misses.first?.miss else { return XCTFail("\(String(describing: lift.latest))") }
        XCTAssertEqual(distance, 80, accuracy: 1e-9, "millimetres of the device's own size")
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
            diagnostics.setDevices(recording.header.devices ?? [])
            var frames = recording.frames
            if let last = frames.last, !last.touches.isEmpty {
                frames.append(TouchFrame(timestamp: last.timestamp + 0.01, touches: [], device: last.device))
            }
            let update = run(diagnostics, frames)
            let verdict = try XCTUnwrap(update?.latest?.verdict, file.lastPathComponent)
            guard let expected = recording.header.expected else { continue }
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
                       "Nichts erkannt: Ein Finger zeigt, klickt und scrollt wie gewohnt. Dexterity nutzt einen Finger nur zum Streichen am Rand.")
        XCTAssertEqual(TouchVerdict.nothing(fingers: 4, misses: []).details, [])
    }

    /// `RuleIndex.unmatched` says why `match` found nothing, as `match` decides it.
    func testWhyAnIndexMatchedNothing() {
        let onlyMail = Rule(name: "Mail", trigger: .trackpadTap(fingers: 4, zone: .upper), onlyInApps: ["com.apple.mail"], actions: [.hideFrontApp])
        let index = RuleIndex(rules: [onlyMail], excludedApps: ["com.apple.Terminal"])
        let tap = Trigger.trackpadTap(fingers: 4, zone: .topLeft)
        XCTAssertNil(index.match(tap, frontBundleID: "com.apple.Safari"))
        XCTAssertEqual(index.unmatched(tap, frontBundleID: "com.apple.Safari"), .onlyInOtherApps)
        XCTAssertEqual(index.unmatched(tap, frontBundleID: "com.apple.Terminal"), .appExcluded)
        XCTAssertEqual(index.unmatched(.trackpadTap(fingers: 4, zone: .bottomLeft), frontBundleID: "com.apple.Safari"), .noRule)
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
        XCTAssertEqual(TouchRecordingLabel.suggestions(for: "edge-r"), ["edge-right-up", "edge-right-down"])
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
