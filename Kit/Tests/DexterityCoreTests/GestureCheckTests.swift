import XCTest
@testable import DexterityCore

/// The gesture check (#79, ADR-0045): the plan, what the visualizer's check arms for a step, how a touch is
/// judged, the run's progress and the results file.
final class GestureCheckPlanTests: XCTestCase {
    private let plan = GestureCheckPlan.standard

    func testIDsAreUniqueAndUsableAsRecordingNames() {
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
        for step in plan {
            XCTAssertEqual(TouchRecordingLabel.slug(step.id), step.id, "\(step.id) names a file as it is")
        }
    }

    func testTheRecordingsStillNeededAreAsked() {
        let ids = Set(plan.map(\.id))
        for id in ["swipe3-up-left", "swipe3-up-right", "swipe3-down-left", "swipe3-down-right", "swipe4-up-left", "swipe4-down-right",
                   "swipe3-up", "swipe3-down", "swipe3-left", "swipe3-right",
                   "swipe2-from-left", "swipe2-from-right", "swipe2-from-top", "swipe2-from-bottom", "scroll-from-edge", "scroll-to-edge",
                   "rotate2-cw", "rotate2-ccw", "rotate3-cw", "rotate3-ccw", "rotate5-cw", "rotate5-ccw",
                   "pinch2-turning-in", "pinch2-turning-out", "rotate2-small", "scroll-arc", "rest2-point",
                   "hold2", "hold3", "hold4", "hold5", "tiptap1-left", "tiptap1-right", "tiptap2-left", "tiptap2-right",
                   "tiptap3-left", "tiptap3-right", "rest-then-swipe3", "rest-then-swipe4", "tiptap-between", "scroll2-late",
                   "rest-hand3", "rest-hand4", "rest-palm", "tap1", "tap2", "doubletap1", "doubletap2", "click3", "click4", "click5"] {
            XCTAssertTrue(ids.contains(id), id)
        }
    }

    func testGroupsComeInOrderAndOnce() {
        var seen: [GestureCheckGroup] = []
        for step in plan where seen.last != step.group {
            XCTAssertFalse(seen.contains(step.group), "\(step.group) comes back after another group")
            seen.append(step.group)
        }
        XCTAssertEqual(seen, GestureCheckGroup.allCases)
    }

    func testWhatAStepJudgesIsArmedAndManualStepsArmNothing() {
        for step in plan {
            switch step.kind {
            case .expect(let trigger): XCTAssertTrue(step.arm.contains(trigger), step.id)
            case .expectNone(let triggers): XCTAssertTrue(triggers.isSubset(of: step.arm), step.id)
            case .observe: XCTAssertGreaterThan(step.repetitions, 0, step.id)
            case .manual:
                XCTAssertTrue(step.arm.isEmpty, step.id)
                XCTAssertEqual(step.repetitions, 0, step.id)
            }
            XCTAssertFalse(step.arm.contains { $0.clickFingers != nil || $0.isDoubleTap }, "\(step.id): never clicks or double taps")
        }
    }

    func testSwipeStepsArmEveryDirectionOfTheirCountAndEdgeSwipesOnlyTheirEdge() {
        let step = try! XCTUnwrap(plan.first { $0.id == "swipe3-up" })
        XCTAssertEqual(step.arm, GestureCheckPlan.swipes(fingers: 3))
        XCTAssertEqual(plan.first { $0.id == "swipe2-from-top" }?.arm, [.trackpadEdgeSwipe(edge: .top)])
        XCTAssertEqual(plan.first { $0.id == "rest-then-swipe4" }?.arm,
                       [.trackpadSwipe(fingers: 4, direction: .up), .trackpadHold(fingers: 4)])
    }

    func testAboutFifteenMinutes() {
        let touches = plan.map(\.repetitions).reduce(0, +)
        XCTAssertLessThanOrEqual(touches, 250)
        XCTAssertGreaterThan(touches, 150)
    }

    func testEveryStepSaysWhatToDoInEveryLanguage() {
        for language in Loc.languages {
            Loc.$override.withValue(language) {
                for step in plan {
                    XCTAssertFalse(step.instruction.isEmpty, "\(language) \(step.id)")
                    XCTAssertFalse(step.instruction.contains("%"), "\(language) \(step.id): \(step.instruction)")
                    if let hint = step.hint { XCTAssertFalse(hint.isEmpty) }
                    XCTAssertFalse(step.group.title.isEmpty)
                }
            }
        }
        Loc.$override.withValue("en") {
            XCTAssertEqual(plan.first { $0.id == "swipe3-up-right" }?.instruction, "Make this gesture: 3-finger swipe to the top right.")
            XCTAssertTrue(plan.first { $0.id == "middle-click-rule" }!.instruction.contains("“Middle click with a 3-finger click”"),
                          "the ready-made rule's real name")
        }
    }
}

final class GestureCheckDiagnosticsTests: XCTestCase {
    private let settings = GestureSettings()

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame],
                     real: [Int: TouchDiagnostics.Real] = [:]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for (i, frame) in frames.enumerated() { last = diagnostics.observe(frame, real: real[i] ?? .none) }
        return last
    }

    /// Three fingers moving 40° off the horizontal: a diagonal where diagonals are armed, a swipe right where not.
    private func swipe40() -> [TouchFrame] {
        let dx = 0.2, dy = 0.2 * tan(40 * Double.pi / 180)
        return (0...10).map { i in
            let f = Double(i) / 10
            return TouchFrame(timestamp: Double(i) * 0.015, touches: (0..<3).map {
                TouchPoint(id: $0, x: 0.3 + Double($0) * 0.04 + dx * f, y: 0.3 + dy * f)
            })
        } + [TouchFrame(timestamp: 0.2, touches: [])]
    }

    /// The steps that must recognize nothing are done with ordinary scrolls: each real two-finger scroll must be
    /// an attempt (and a passed one), or such a step could never be finished.
    func testRealScrollsAreAttemptsOfAStepThatMustRecognizeNothing() throws {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("noise-scroll-") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThanOrEqual(files.count, 4)
        for id in ["scroll-arc", "scroll-from-edge", "scroll2-late"] {
            let planned = try XCTUnwrap(GestureCheckPlan.standard.first { $0.id == id })
            let step = GestureCheckStep(id: planned.id, group: planned.group, kind: planned.kind, ask: planned.ask,
                                        repetitions: 1000, arm: planned.arm, fingers: planned.fingers)
            for file in files {
                let recording = try TouchRecording.decode(String(contentsOf: file, encoding: .utf8))
                let diagnostics = TouchDiagnostics(settings: settings)
                diagnostics.configure(realTriggers: [], checkTriggers: step.arm, settings: settings)
                var run = GestureCheckRun(steps: [step])
                for frame in recording.frames { _ = run.observe(diagnostics.observe(frame, real: .none)) }
                let attempts = run.currentRecord?.attempts ?? []
                XCTAssertFalse(attempts.isEmpty, "\(id), \(file.lastPathComponent): a scroll is an attempt")
                XCTAssertTrue(attempts.allSatisfy { $0.result == .passed }, "\(id), \(file.lastPathComponent): \(attempts)")
            }
        }
    }

    /// A click the trackpad module judged, in a touch the check then takes for a tap at the lift (the `click3`
    /// steps look for exactly that): the verdict carries what the check recognized.
    func testWhatTheCheckRecognizesAtTheLiftReachesAVerdictTheClickAlreadyGave() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [], checkTriggers: [.trackpadTap(fingers: 3)], settings: settings)
        func frame(_ t: Double, _ down: Bool) -> TouchFrame {
            TouchFrame(timestamp: t, touches: down ? (0..<3).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) } : [])
        }
        _ = diagnostics.observe(frame(0, true), real: .none)
        _ = diagnostics.observe(frame(0.02, true), real: .none)
        XCTAssertNil(diagnostics.click(.clickFingersUnknown, device: nil).latest?.checked)
        _ = diagnostics.observe(frame(0.05, true), real: .none)
        let lifted = diagnostics.observe(frame(0.08, false), real: .none)
        XCTAssertEqual(lifted.latest?.verdict, .clickFingersUnknown, "the click's verdict stays")
        XCTAssertEqual(lifted.latest?.checked?.withTapZone(nil), .trackpadTap(fingers: 3))
    }

    func testAStepsTriggersAreCheckedOnTopOfTheRealOnes() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [], settings: settings)
        XCTAssertEqual(run(diagnostics, swipe40())?.latest?.checked, .trackpadSwipe(fingers: 3, direction: .right))
        diagnostics.configure(realTriggers: [], checkTriggers: GestureCheckPlan.swipes(fingers: 3), settings: settings)
        let update = run(diagnostics, swipe40())
        XCTAssertEqual(update?.latest?.verdict, .unarmed(.trackpadSwipe(fingers: 3, direction: .upRight), nil))
        XCTAssertEqual(update?.latest?.checked, .trackpadSwipe(fingers: 3, direction: .upRight))
        // Cleared: as before.
        diagnostics.configure(realTriggers: [], checkTriggers: [], settings: settings)
        XCTAssertEqual(run(diagnostics, swipe40())?.latest?.checked, .trackpadSwipe(fingers: 3, direction: .right))
    }

    /// The step's triggers count as rules of `checkedTriggers(for:)`, which is unchanged: rotations both ways
    /// are checked only because the step arms them.
    func testTheStepsTriggersCountAsRules() {
        let step = GestureCheckPlan.rotations(fingers: 2)
        XCTAssertFalse(TouchDiagnostics.checkedTriggers.contains { $0.isRotate })
        XCTAssertTrue(TouchDiagnostics.checkedTriggers(for: step).isSuperset(of: step))
    }

    /// The real session fired the straight swipe it was armed for; the check, armed for the step, saw the diagonal.
    func testTheVerdictCarriesWhatTheCheckRecognized() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadSwipe(fingers: 3, direction: .right)],
                              checkTriggers: GestureCheckPlan.swipes(fingers: 3), settings: settings)
        let right = Trigger.trackpadSwipe(fingers: 3, direction: .right)
        let update = run(diagnostics, swipe40(), real: [3: TouchDiagnostics.Real(fired: (right, .paused))])
        XCTAssertEqual(update?.latest?.verdict, .handled(right, .paused))
        XCTAssertEqual(update?.latest?.checked, .trackpadSwipe(fingers: 3, direction: .upRight))
        let step = try! XCTUnwrap(GestureCheckPlan.standard.first { $0.id == "swipe3-up-right" })
        guard case .attempt(let attempt) = GestureCheckJudge.judge(step, update!.latest!) else { return XCTFail() }
        XCTAssertEqual(attempt.result, .passed)
    }

    /// A one-finger tap is ordinary pointing without a rule for it; with the tap step armed it gets a verdict, from
    /// the frames' own phases and button state, with nothing armed in the real session.
    func testAOneFingerTapIsJudgedWhenTheStepArmsIt() {
        let tap = [TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.4, y: 0.5, phase: .touching)], pressed: false),
                   TouchFrame(timestamp: 0.05, touches: [TouchPoint(id: 1, x: 0.4, y: 0.5, phase: .touching)], pressed: false),
                   TouchFrame(timestamp: 0.1, touches: [])]
        let diagnostics = TouchDiagnostics(settings: settings)
        XCTAssertNil(run(diagnostics, tap)?.latest)
        diagnostics.configure(realTriggers: [], checkTriggers: [.trackpadTap(fingers: 1)], settings: settings)
        let latest = run(diagnostics, tap)?.latest
        XCTAssertEqual(latest?.checked?.withoutZone, .trackpadTap(fingers: 1))
        let step = try! XCTUnwrap(GestureCheckPlan.standard.first { $0.id == "tap1" })
        guard case .attempt(let attempt) = GestureCheckJudge.judge(step, latest!) else { return XCTFail() }
        XCTAssertEqual(attempt.result, .passed, "a tap in a quarter is the tap the step asks for")
    }

    /// A click rule is the real rules' alone: the module judges those clicks, the check never takes them over.
    func testACheckTriggerNeverMakesAClickTheModules() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [], checkTriggers: [.trackpadClick(fingers: 3)], settings: settings)
        let points = (0..<3).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5, phase: .touching) }
        let update = run(diagnostics, [TouchFrame(timestamp: 0, touches: points, pressed: false),
                                       TouchFrame(timestamp: 0.05, touches: points, pressed: true),
                                       TouchFrame(timestamp: 0.3, touches: points, pressed: false),
                                       TouchFrame(timestamp: 0.35, touches: [])])
        XCTAssertEqual(update?.latest?.verdict.trigger?.clickFingers, 3, "the check still tells the click no rule uses")
    }
}

final class GestureCheckJudgeTests: XCTestCase {
    private let plan = GestureCheckPlan.standard
    private func step(_ id: String) -> GestureCheckStep { plan.first { $0.id == id }! }

    /// As the diagnostics give it: the gesture a verdict names is what the check recognized, unless `checked`
    /// says otherwise.
    private func verdict(_ verdict: TouchVerdict, fingers: Int, checked: Trigger? = nil, session: Int = 1) -> SessionVerdict {
        SessionVerdict(session: session, fingers: fingers, verdict: verdict, checked: checked ?? verdict.trigger)
    }

    private func result(_ step: GestureCheckStep, _ v: SessionVerdict) -> GestureCheckAttempt.Result? {
        if case .attempt(let attempt) = GestureCheckJudge.judge(step, v) { return attempt.result }
        return nil
    }

    func testExpect() {
        let upRight = Trigger.trackpadSwipe(fingers: 3, direction: .upRight)
        XCTAssertEqual(result(step("swipe3-up-right"), verdict(.unarmed(upRight, .noRule), fingers: 3, checked: upRight)), .passed)
        XCTAssertEqual(result(step("swipe3-up-right"), verdict(.unarmed(.trackpadSwipe(fingers: 3, direction: .up), nil), fingers: 3)),
                       .failed)
        XCTAssertEqual(result(step("swipe3-up-right"), verdict(.nothing(fingers: 3, misses: []), fingers: 3)), .failed)
        XCTAssertEqual(result(step("swipe3-up-right"), verdict(.nothing(fingers: 4, misses: []), fingers: 4)), .failed, "too many: a fail")
        XCTAssertNil(result(step("swipe3-up-right"), verdict(.nothing(fingers: 2, misses: []), fingers: 2)), "too few: stray")
        XCTAssertEqual(result(step("tap2"), verdict(.unarmed(.trackpadTap(fingers: 2, zone: .bottomLeft), nil), fingers: 2)), .passed)
        XCTAssertEqual(result(step("hold3"), verdict(.handled(.trackpadHold(fingers: 3), .paused), fingers: 3)), .passed)
    }

    func testAClickOnAButtonIsNoAttempt() {
        let clicked = SessionVerdict(session: 1, fingers: 1, verdict: .nothing(fingers: 1, misses: [
            RecognizerMiss(kind: .tap(fingers: 1), miss: .tapClicked)]))
        XCTAssertNil(result(step("tap1"), clicked))
        XCTAssertNil(result(step("scroll-from-edge"), verdict(.unarmed(.trackpadClick(fingers: 2), nil), fingers: 2)))
        XCTAssertEqual(result(step("click3"), verdict(.unarmed(.trackpadClick(fingers: 3), nil), fingers: 3)), .observed,
                       "a click step keeps its clicks")
    }

    func testExpectNone() {
        let scroll = step("scroll-from-edge")
        XCTAssertEqual(result(scroll, verdict(.nothing(fingers: 2, misses: []), fingers: 2)), .passed)
        XCTAssertEqual(result(scroll, verdict(.unarmed(.trackpadEdgeSwipe(edge: .left), nil), fingers: 2)), .failed)
        XCTAssertEqual(result(scroll, verdict(.unarmed(.trackpadPinch(fingers: 2, direction: .inward), nil), fingers: 2)), .passed,
                       "only the named gestures fail it")
        XCTAssertNil(result(step("tiptap-between"), verdict(.nothing(fingers: 2, misses: []), fingers: 2)), "too few: stray")
    }

    func testObserveAndManual() {
        XCTAssertEqual(result(step("rest-hand3"), verdict(.handled(.trackpadHold(fingers: 3), .paused), fingers: 3)), .observed)
        XCTAssertEqual(result(step("rest-hand3"), verdict(.nothing(fingers: 4, misses: []), fingers: 4)), .observed)
        XCTAssertNil(result(step("hold-and-pause"), verdict(.nothing(fingers: 3, misses: []), fingers: 3)))
    }

    func testAttemptsAreInEnglish() {
        Loc.$override.withValue("de") {
            let misses = [RecognizerMiss(kind: .swipe(fingers: 3), miss: .swipeTooShort(moved: 0.05, needed: 0.12))]
            guard case .attempt(let attempt) = GestureCheckJudge.judge(step("swipe3-up"), verdict(.nothing(fingers: 3, misses: misses), fingers: 3)) else {
                return XCTFail()
            }
            XCTAssertEqual(attempt.verdict, "Nothing recognized with 3 fingers.")
            XCTAssertEqual(attempt.misses, [GestureCheckAttempt.Miss(gesture: "3-finger swipe", reason: "The fingers moved 5% of the trackpad; a swipe needs 12%.")])
        }
    }
}

final class GestureCheckRunTests: XCTestCase {
    private let steps = [
        GestureCheckStep(id: "hold3", group: .rests, kind: .expect(.trackpadHold(fingers: 3)), ask: .gesture(.hold), repetitions: 2,
                         arm: [], fingers: 3),
        GestureCheckStep(id: "rest-hand3", group: .rests, kind: .observe, ask: .restHand(fingers: 3), repetitions: 1, arm: [], fingers: 3),
        GestureCheckStep(id: "hold-and-pause", group: .holdsWithRules, kind: .manual, ask: .holdAndPause, repetitions: 0, arm: [], fingers: 1)
    ]
    private let hold = Trigger.trackpadHold(fingers: 3)

    /// As the diagnostics give it: the gesture a verdict names is what the check recognized, unless `checked`
    /// says otherwise.
    private func update(session: Int, touching: Bool, verdict: TouchVerdict?, fingers: Int = 3, checked: Trigger? = nil) -> TouchVisualizerUpdate {
        TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: []), device: nil, session: session, touching: touching,
                              fingers: fingers, latest: verdict.map { SessionVerdict(session: session, fingers: fingers, verdict: $0, checked: checked ?? $0.trigger) })
    }

    func testATouchIsJudgedOnceWhenItIsOverAndTheStepMovesOn() {
        var run = GestureCheckRun(steps: steps)
        XCTAssertNil(run.observe(update(session: 1, touching: true, verdict: .handled(hold, .paused))), "fingers still down")
        guard case .attempt(let first)? = run.observe(update(session: 1, touching: false, verdict: .handled(hold, .paused))) else {
            return XCTFail()
        }
        XCTAssertEqual(first.result, .passed)
        XCTAssertNil(run.observe(update(session: 1, touching: false, verdict: .handled(hold, .paused))), "judged once")
        XCTAssertEqual(run.observe(update(session: 2, touching: false, verdict: .nothing(fingers: 1, misses: []), fingers: 1)), .stray)
        guard case .stepDone? = run.observe(update(session: 3, touching: false, verdict: .nothing(fingers: 3, misses: []))) else {
            return XCTFail()
        }
        XCTAssertEqual(run.current?.id, "rest-hand3")
        XCTAssertEqual(run.records[0].attempts.map(\.result), [.passed, .failed])
        XCTAssertEqual(run.records[0].strayTouches, 1)
        XCTAssertEqual(run.status(of: 0), .failed)
        XCTAssertNil(run.lastAttempt, "a new step shows nothing of the one before")
    }

    /// A touch that began before the step is not one of its attempts, even when its verdict comes later.
    func testTouchesFromBeforeTheStepDoNotCount() {
        var run = GestureCheckRun(steps: steps)
        _ = run.observe(update(session: 5, touching: true, verdict: nil))
        run.restartStep()
        XCTAssertNil(run.observe(update(session: 5, touching: false, verdict: .handled(hold, .paused))))
        XCTAssertTrue(run.records[0].attempts.isEmpty)
        // A newer session whose update was coalesced with the start of the one after it still counts.
        guard case .attempt? = run.observe(update(session: 7, touching: true, verdict: nil).with(latest: SessionVerdict(
            session: 6, fingers: 3, verdict: .handled(hold, .paused)))) else { return XCTFail() }
    }

    /// A gesture made in the visualizer before "Check Gestures…" is no attempt of the first step: the run starts
    /// after the newest session the window has seen (Gemini's review of #79).
    func testTouchesFromBeforeTheRunDoNotCount() {
        let old = SessionVerdict(session: 5, fingers: 3, verdict: .unarmed(hold, nil), checked: hold)
        var run = GestureCheckRun(steps: steps, startingAfter: 5)
        XCTAssertNil(run.observe(update(session: 5, touching: false, verdict: nil).with(latest: old)))
        XCTAssertNil(run.observe(update(session: 6, touching: true, verdict: nil).with(latest: old)), "the next touch begins")
        XCTAssertTrue(run.records[0].attempts.isEmpty)
        XCTAssertEqual(run.records[0].strayTouches, 0)
        // Skipped before any update came: the old verdict is not the next step's either.
        var skipped = GestureCheckRun(steps: [steps[1], steps[0]], startingAfter: 5)
        skipped.skip()
        XCTAssertNil(skipped.observe(update(session: 6, touching: true, verdict: nil).with(latest: old)))
        XCTAssertTrue(skipped.records[1].attempts.isEmpty)
        // The first touch after the start counts.
        guard case .attempt? = run.observe(update(session: 6, touching: false, verdict: nil).with(latest: SessionVerdict(
            session: 6, fingers: 3, verdict: .unarmed(hold, nil), checked: hold))) else { return XCTFail() }
    }

    /// The check is armed with the step's rivals, the real session is not: what the real session recognized is
    /// not what the check recognized. A rule of the user's for the expected gesture must not turn a touch the
    /// check let go into a passed attempt. Clicks are the trackpad module's alone, so theirs is taken.
    func testWhatOnlyTheRealSessionRecognizedIsNotRecognizedByTheCheck() {
        let real = SessionVerdict(session: 1, fingers: 3, verdict: .handled(hold, .paused), checked: nil)
        XCTAssertNil(GestureCheckJudge.recognized(real))
        guard case .attempt(let attempt) = GestureCheckJudge.judge(steps[0], real) else { return XCTFail() }
        XCTAssertEqual(attempt.result, .failed)
        XCTAssertNil(attempt.recognized)
        let click = SessionVerdict(session: 2, fingers: 3, verdict: .unarmed(.trackpadClick(fingers: 3), nil), checked: nil)
        XCTAssertEqual(GestureCheckJudge.recognized(click), .trackpadClick(fingers: 3))
    }

    func testSkipBackStopAndAnswers() {
        var run = GestureCheckRun(steps: steps)
        run.skip()
        XCTAssertEqual(run.status(of: 0), .skipped)
        run.back()
        XCTAssertEqual(run.current?.id, "hold3")
        XCTAssertEqual(run.status(of: 0), .notReached, "back starts the step over")
        var left = GestureCheckRun(steps: [steps[1], steps[0]])
        left.skip()
        _ = left.observe(update(session: 1, touching: false, verdict: .handled(hold, .paused)))
        XCTAssertEqual(left.records[1].attempts.count, 1)
        left.back()
        XCTAssertTrue(left.records[1].attempts.isEmpty, "and so does the step it left, when it comes back")
        run.skip()
        run.skip()
        run.answer(.doesNotWork, note: "  The lift ran the rule.  ")
        XCTAssertTrue(run.isFinished)
        XCTAssertEqual(run.status(of: 2), .doesNotWork)
        XCTAssertEqual(run.records[2].note, "The lift ran the rule.")
        XCTAssertEqual(run.summary.map(\.failed), [0, 1])
        XCTAssertEqual(run.summary.map(\.notDone), [2, 0])

        var stopped = GestureCheckRun(steps: steps)
        _ = stopped.observe(update(session: 1, touching: false, verdict: .handled(hold, .paused)))
        stopped.stop()
        XCTAssertTrue(stopped.isFinished)
        XCTAssertNil(stopped.current)
        XCTAssertEqual(stopped.status(of: 0), .incomplete)
        XCTAssertEqual(stopped.status(of: 1), .notReached)
        XCTAssertNil(stopped.observe(update(session: 2, touching: false, verdict: .handled(hold, .paused))), "nothing after a stop")
    }

    func testManualStepsTakeNoTouchesAndNotesAreCapped() {
        var run = GestureCheckRun(steps: [steps[2]])
        XCTAssertNil(run.observe(update(session: 1, touching: false, verdict: .handled(hold, .paused))))
        run.setNote(String(repeating: "x", count: 5000))
        XCTAssertEqual(run.records[0].note?.count, GestureCheckRun.maxNoteLength)
        run.answer(.works, note: "  ")
        XCTAssertNil(run.records[0].note)
        XCTAssertEqual(run.summary.first?.passed, 1)
    }
}

private extension TouchVisualizerUpdate {
    func with(latest: SessionVerdict) -> TouchVisualizerUpdate {
        var copy = self
        copy.latest = latest
        return copy
    }
}

final class GestureCheckResultsTests: XCTestCase {
    private func sampleRun() -> GestureCheckRun {
        var run = GestureCheckRun(steps: Array(GestureCheckPlan.standard.prefix(2)))
        let upLeft = Trigger.trackpadSwipe(fingers: 3, direction: .upLeft)
        _ = run.observe(TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: []), device: nil, session: 1, touching: false,
                                              fingers: 3, latest: SessionVerdict(session: 1, fingers: 3, verdict: .unarmed(upLeft, .noRule), checked: upLeft)))
        run.setRecording("swipe3-up-left.dexterity-touches.jsonl", ofStep: 0)
        run.setNote("Felt fine")
        return run
    }

    func testRoundTripAndText() throws {
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        var results = GestureCheckResults.make(sampleRun(), run: "2026-12-18-143205", started: started, saved: started + 60,
                                               ending: .stopped, app: .init(version: "0.9", build: "42", macOS: "27.2"))
        results.environment = GestureCheckEnvironment.make(
            devices: [TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115, forceTouch: true)],
            settings: GestureSettings(), preferences: TrackpadPreferences(builtIn: ["Clicking": .number(1)], dock: [:], global: [:]))
        let data = try results.encoded()
        let back = try GestureCheckResults.decode(data)
        XCTAssertEqual(back, results)
        XCTAssertEqual(back.steps.first?.attempts.first?.recognized, .trackpadSwipe(fingers: 3, direction: .upLeft))
        XCTAssertEqual(back.steps.first?.status, .incomplete)
        XCTAssertEqual(back.steps.first?.note, "Felt fine")
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("\"id\" : 7"), "never the device's number")
        XCTAssertTrue(json.contains("\"builtIn.Clicking\" : \"1\""))
        XCTAssertTrue(json.contains("\"bluetooth\" : \"absent\""))
        let text = Loc.$override.withValue("ru") { back.text }
        XCTAssertTrue(text.contains("swipe3-up-left [expect] incomplete, 1/1 passed of 5"), text)
        XCTAssertTrue(text.contains("1. passed: 3-finger swipe to the top left (3 fingers, touch 1)"), text)
        XCTAssertTrue(text.contains("Device: magicTrackpad, 160 × 115 mm, Force Touch"), text)
        XCTAssertTrue(text.contains("Clicks without the button: tapToClick"), text)
        XCTAssertTrue(text.contains("note: Felt fine"))
    }

    func testEnglishWhateverTheAppsLanguage() {
        let results = Loc.$override.withValue("uk") {
            GestureCheckResults.make(sampleRun(), run: "2026-12-18-143205", started: Date(), saved: Date(), ending: .finished, app: nil)
        }
        XCTAssertEqual(results.steps.first?.expected, ["3-finger swipe to the top left"])
        XCTAssertEqual(results.steps.first?.attempts.first?.recognizedTitle, "3-finger swipe to the top left")
    }

    func testDecodingIsLenient() throws {
        let empty = try GestureCheckResults.decode(Data("{}".utf8))
        XCTAssertEqual(empty.steps, [])
        XCTAssertEqual(empty.version, GestureCheckResults.currentVersion)
        let odd = try GestureCheckResults.decode(Data("""
        {"run":"x","steps":[{"id":"a","attempts":[{"result":"passed","recognized":{"trackpadWiggle":{}}}]}],"environment":7}
        """.utf8))
        XCTAssertEqual(odd.steps.first?.id, "a")
        XCTAssertNil(odd.steps.first?.attempts.first?.recognized, "a trigger from a newer version is left out")
        XCTAssertNil(odd.environment)
    }

    func testRunNames() {
        let date = Date(timeIntervalSince1970: 1_797_604_325)  // 2026-12-18 14:32:05 UTC
        let name = GestureCheckRunName.make(date, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(name, "2026-12-18-143205")
        XCTAssertTrue(GestureCheckRunName.isValid(name))
        for bad in ["", "../x", "2026-12-18-1432", "2026-12-18-14320a", "2026-12-18/143205", "２026-12-18-143205", "2026-12-18-143205 "] {
            XCTAssertFalse(GestureCheckRunName.isValid(bad), bad)
        }
    }
}
