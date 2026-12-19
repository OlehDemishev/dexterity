import XCTest
@testable import DexterityCore

/// The sensitivity steps (#62, ADR-0047): the settings, the one place that applies them, and what each kind moves. The
/// recordings are in `SensitivityFixtureTests`.
final class SensitivityTests: XCTestCase {
    private func decode(_ json: String) throws -> GestureSettings {
        try JSONDecoder().decode(GestureSettings.self, from: Data(json.utf8))
    }

    private func settings(_ kind: SensitivityKind, _ step: Int) -> GestureSettings {
        var s = GestureSettings()
        s.sensitivity[kind] = step
        return s
    }

    // MARK: - The file

    func testMissingOrUnreadableIsTheMiddleAndBeyondIsClamped() throws {
        XCTAssertEqual(try decode("{}").sensitivity, GestureSensitivity())
        XCTAssertEqual(try decode(#"{"sensitivity":{}}"#).sensitivity, GestureSensitivity())
        XCTAssertEqual(try decode(#"{"sensitivity":"more"}"#).sensitivity, GestureSensitivity())
        XCTAssertEqual(try decode(#"{"sensitivity":[1,2]}"#).sensitivity, GestureSensitivity())
        XCTAssertEqual(try decode(#"{"sensitivity":null}"#).sensitivity, GestureSensitivity())
        let s = try decode(#"{"sensitivity":{"taps":1,"swipes":-9,"pinches":"high","rotations":null,"holds":7,"following":1.6,"shapes":-1.2}}"#).sensitivity
        XCTAssertEqual(s.taps, 1)
        XCTAssertEqual(s.swipes, -2)
        XCTAssertEqual(s.pinches, 0)
        XCTAssertEqual(s.rotations, 0)
        XCTAssertEqual(s.holds, 2)
        XCTAssertEqual(s.following, 2)
        XCTAssertEqual(s.shapes, -1)
        // Not a number at all, and a number too large for a step.
        XCTAssertEqual(GestureSensitivity.step(from: .nan), 0)
        XCTAssertEqual(GestureSensitivity.step(from: .infinity), 0)
        XCTAssertEqual(GestureSensitivity.step(from: 1e30), 2)
        XCTAssertEqual(GestureSensitivity.step(from: -1e30), -2)
    }

    func testSettingAStepClampsToo() {
        var s = GestureSensitivity()
        s.taps = 99
        s.swipes = -99
        XCTAssertEqual(s.taps, 2)
        XCTAssertEqual(s.swipes, -2)
        XCTAssertEqual(GestureSensitivity(taps: 5, swipes: -5).taps, 2)
    }

    func testOnlyWhatIsNotNormalIsWritten() throws {
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(GestureSettings()), as: UTF8.self).contains("sensitivity"))
        var s = GestureSettings()
        s.sensitivity.swipes = 1
        s.sensitivity.holds = -2
        let text = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        XCTAssertTrue(text.contains(#""swipes":1"#) && text.contains(#""holds":-2"#), text)
        XCTAssertFalse(text.contains("taps"), text)
        XCTAssertEqual(try decode(text), s)
        // The keys before #62 are as they were.
        for key in ["tapMaxDuration", "tapMaxMovement", "swipeMinDistance", "pinchMinRatioChange", "invertY", "doubleTapInterval"] {
            XCTAssertTrue(text.contains(key), key)
        }
    }

    func testAnOldFileIsReadAsBeforeAndNoSchemaVersionMoved() throws {
        let old = #"{"schemaVersion":1,"activeProfile":"default","showHUD":true,"excludedApps":[],"gestures":{"tapMaxDuration":0.3,"tapMaxMovement":0.04,"swipeMinDistance":0.12,"pinchMinRatioChange":0.35,"invertY":false}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.gestures.sensitivity, GestureSensitivity())
        XCTAssertEqual(settings.gestures.tapMaxDuration, 0.3)
        XCTAssertEqual(settings.schemaVersion, 1)
        XCTAssertEqual(ConfigSchema.currentVersion, 1)
    }

    // MARK: - The one place

    func testTheMiddleStepIsExactlyToday() {
        let raw = GestureSettings()
        XCTAssertEqual(raw.effective, raw)
        // Odd raw numbers (a hand-edited file) are not touched either.
        var odd = GestureSettings(tapMaxDuration: 0.9, tapMaxMovement: 0.5, swipeMinDistance: 0.01, pinchMinRatioChange: 2)
        odd.hold.duration = 0.123456789
        XCTAssertEqual(odd.effective, odd)
        XCTAssertEqual(odd.effective.hold.duration.bitPattern, odd.hold.duration.bitPattern)
    }

    func testApplyingTwiceChangesNothing() {
        var s = GestureSettings()
        for kind in SensitivityKind.allCases { s.sensitivity[kind] = 2 }
        let once = s.effective
        XCTAssertNotEqual(once, s)
        XCTAssertEqual(once.effective, once)
        XCTAssertTrue(once.sensitivity.isNormal)
    }

    func testTheArbiterAndEverySessionApplyItOnce() {
        var s = GestureSettings()
        s.sensitivity.swipes = 2
        let want = s.effective.swipeMinDistance
        XCTAssertLessThan(want, s.swipeMinDistance)
        let arbiter = GestureArbiter(settings: s)
        XCTAssertEqual(arbiter.settings.swipeMinDistance, want)
        arbiter.configure(activeTriggers: [.trackpadSwipe(fingers: 3, direction: .up)], settings: s)
        XCTAssertEqual(arbiter.settings.swipeMinDistance, want)
        // Settings that were already applied are not applied again, by the arbiter or by anyone.
        arbiter.configure(activeTriggers: [.trackpadSwipe(fingers: 3, direction: .up)], settings: s.effective)
        XCTAssertEqual(arbiter.settings.swipeMinDistance, want)
        // Touch sessions, and the visualizer's check which is made of them.
        let sessions = TouchSessions(settings: s)
        sessions.configure(activeTriggers: [.trackpadSwipe(fingers: 3, direction: .up)], settings: s)
        sessions.setDevices([TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)])
        XCTAssertEqual(sessions.recognizers(of: 1).compactMap { ($0 as? SwipeRecognizer)?.settings.swipeMinDistance }, [want])
        let diagnostics = TouchDiagnostics(settings: s)
        diagnostics.configure(realTriggers: [.trackpadSwipe(fingers: 3, direction: .up)], settings: s)
        diagnostics.setDevices([TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)])
    }

    func testASwipeJustBelowTheMiddleDistanceFiresAtAMoreSensitiveStepOnly() {
        // Three fingers move 0.1 of the trackpad: short of 0.12, past 0.12 × 0.85 = 0.102? No: 0.11 is past it.
        func frames() -> [TouchFrame] {
            var list: [TouchFrame] = []
            for i in 0...10 {
                let y = 0.4 + 0.11 * Double(i) / 10
                list.append(TouchFrame(timestamp: Double(i) * 0.015, touches: (0..<3).map { TouchPoint(id: $0, x: 0.3 + 0.06 * Double($0), y: y) }))
            }
            list.append(TouchFrame(timestamp: 0.2, touches: []))
            return list
        }
        func fired(_ s: GestureSettings) -> [Trigger] {
            let arbiter = GestureArbiter(settings: s)
            arbiter.configure(activeTriggers: [.trackpadSwipe(fingers: 3, direction: .up)], settings: s)
            return frames().flatMap { arbiter.process($0) }
        }
        XCTAssertEqual(fired(GestureSettings()), [])
        XCTAssertEqual(fired(settings(.swipes, 2)), [.trackpadSwipe(fingers: 3, direction: .up)])
        // Another kind's step does not move it.
        XCTAssertEqual(fired(settings(.taps, 2)), [])
    }

    // MARK: - What each kind moves

    func testTapsMoveTimeAndMovementOfTapsAndTapsBesideRestingFingers() {
        let raw = GestureSettings()
        let up = settings(.taps, 2).effective
        XCTAssertGreaterThan(up.tapMaxDuration, raw.tapMaxDuration)
        XCTAssertGreaterThan(up.tapMaxMovement, raw.tapMaxMovement)
        XCTAssertGreaterThan(up.taps.smallTapMaxMovementMM, raw.taps.smallTapMaxMovementMM)
        XCTAssertGreaterThan(up.taps.doubleTapMaxDistanceMM, raw.taps.doubleTapMaxDistanceMM)
        // The resting fingers rest at least as long as a tap may last (ADR-0043).
        XCTAssertGreaterThanOrEqual(up.tipTap.minRest, up.tapMaxDuration)
        let down = settings(.taps, -2).effective
        XCTAssertLessThan(down.tapMaxDuration, raw.tapMaxDuration)
        XCTAssertEqual(down.tipTap.minRest, raw.tipTap.minRest)
        // The longest pause of a double tap has a slider of its own: no step moves it.
        for kind in SensitivityKind.allCases {
            XCTAssertEqual(settings(kind, 2).effective.doubleTapInterval, raw.doubleTapInterval)
            XCTAssertEqual(settings(kind, -2).effective.doubleTapInterval, raw.doubleTapInterval)
        }
    }

    func testEachKindMovesOnlyItsOwnNumbers() {
        let raw = GestureSettings()
        func changed(_ s: GestureSettings) -> Set<String> {
            var set = Set<String>()
            if s.tapMaxDuration != raw.tapMaxDuration { set.insert("tapMaxDuration") }
            if s.tapMaxMovement != raw.tapMaxMovement { set.insert("tapMaxMovement") }
            if s.taps != raw.taps { set.insert("taps") }
            if s.swipeMinDistance != raw.swipeMinDistance { set.insert("swipeMinDistance") }
            if s.pinchMinRatioChange != raw.pinchMinRatioChange { set.insert("pinchMinRatioChange") }
            if s.rotate != raw.rotate { set.insert("rotate") }
            if s.hold != raw.hold { set.insert("hold") }
            if s.edgeSlide != raw.edgeSlide { set.insert("edgeSlide") }
            if s.continuous != raw.continuous { set.insert("continuous") }
            if s.shapes != raw.shapes { set.insert("shapes") }
            if s.tipTap != raw.tipTap { set.insert("tipTap") }
            if s.swipes != raw.swipes || s.clicks != raw.clicks || s.doubleTapInterval != raw.doubleTapInterval { set.insert("other") }
            return set
        }
        XCTAssertEqual(changed(settings(.taps, 2).effective), ["tapMaxDuration", "tapMaxMovement", "taps", "tipTap"])
        XCTAssertEqual(changed(settings(.swipes, 2).effective), ["swipeMinDistance"])
        XCTAssertEqual(changed(settings(.pinches, 2).effective), ["pinchMinRatioChange"])
        XCTAssertEqual(changed(settings(.rotations, 2).effective), ["rotate"])
        XCTAssertEqual(changed(settings(.holds, 2).effective), ["hold"])
        XCTAssertEqual(changed(settings(.following, 2).effective), ["edgeSlide", "continuous"])
        XCTAssertEqual(changed(settings(.shapes, 2).effective), ["shapes"])
    }

    func testEasierMeansLessToDoAndHarderMeansMore() {
        let raw = GestureSettings()
        XCTAssertLessThan(settings(.swipes, 1).effective.swipeMinDistance, raw.swipeMinDistance)
        XCTAssertGreaterThan(settings(.swipes, -1).effective.swipeMinDistance, raw.swipeMinDistance)
        XCTAssertLessThan(settings(.pinches, 1).effective.pinchMinRatioChange, raw.pinchMinRatioChange)
        XCTAssertGreaterThan(settings(.pinches, -1).effective.pinchMinRatioChange, raw.pinchMinRatioChange)
        XCTAssertLessThan(settings(.rotations, 1).effective.rotate.minTurn, raw.rotate.minTurn)
        XCTAssertGreaterThan(settings(.rotations, -1).effective.rotate.minTurn, raw.rotate.minTurn)
        XCTAssertLessThan(settings(.holds, 1).effective.hold.duration, raw.hold.duration)
        XCTAssertGreaterThan(settings(.holds, -1).effective.hold.duration, raw.hold.duration)
        XCTAssertLessThan(settings(.following, 1).effective.edgeSlide.fullRangeMM, raw.edgeSlide.fullRangeMM)
        XCTAssertGreaterThan(settings(.following, -1).effective.edgeSlide.fullRangeMM, raw.edgeSlide.fullRangeMM)
        XCTAssertLessThan(settings(.shapes, 1).effective.shapes.minScore, raw.shapes.minScore)
        XCTAssertGreaterThan(settings(.shapes, -1).effective.shapes.minScore, raw.shapes.minScore)
    }

    func testStepsGetStrictlyFartherApart() {
        for kind in SensitivityKind.allCases {
            let values = [-2, -1, 0, 1, 2].map { SensitivityFactors.value(kind, $0) }
            let ordered = kind == .taps ? values.sorted() : values.sorted(by: >)
            XCTAssertEqual(values, ordered, "\(kind) is ordered")
            XCTAssertEqual(Set(values).count, 5, "\(kind) has five different steps")
        }
        XCTAssertEqual(SensitivityFactors.value(.swipes, 0), 1)
        XCTAssertEqual(SensitivityFactors.value(.shapes, 0), 0)
        // No step moves a threshold by more than 40 % (two steps of 20 %).
        for kind in SensitivityKind.allCases where kind != .shapes {
            for step in [-2, -1, 1, 2] { XCTAssertLessThanOrEqual(abs(SensitivityFactors.value(kind, step) - 1), 0.4 + 1e-9) }
        }
        for step in [-2, -1, 1, 2] { XCTAssertLessThanOrEqual(abs(SensitivityFactors.value(.shapes, step)), 0.08 + 1e-9) }
    }

    func testTheFollowingMovesEveryWayAndASpreadInDoublings() {
        let raw = GestureSettings()
        let more = settings(.following, 2).effective
        XCTAssertEqual(more.edgeSlide.fullRangeFallback, raw.edgeSlide.fullRangeFallback * 0.6, accuracy: 1e-12)
        XCTAssertEqual(more.continuous.slideFullRangeMM, raw.continuous.slideFullRangeMM * 0.6, accuracy: 1e-12)
        XCTAssertEqual(more.continuous.turnFullRangeDegrees, raw.continuous.turnFullRangeDegrees * 0.6, accuracy: 1e-12)
        // A doubling is a ratio of 2: 60 % of the way in doublings is 2^0.6.
        XCTAssertEqual(more.continuous.spreadFullRangeRatio, pow(2, 0.6), accuracy: 1e-12)
        XCTAssertGreaterThan(more.continuous.spreadFullRangeRatio, 1)
        // A ratio that is no growth is left as it is.
        var odd = settings(.following, 2)
        odd.continuous.spreadFullRangeRatio = 1
        XCTAssertEqual(odd.effective.continuous.spreadFullRangeRatio, 1)
    }

    func testTheShapeScoreMovesAndTheMarginStays() {
        let raw = GestureSettings()
        let more = settings(.shapes, 2).effective
        XCTAssertEqual(more.shapes.minScore, raw.shapes.minScore - 0.08, accuracy: 1e-12)
        XCTAssertEqual(more.shapes.minMargin, raw.shapes.minMargin)
        XCTAssertEqual(settings(.shapes, -2).effective.shapes.minScore, raw.shapes.minScore + 0.08, accuracy: 1e-12)
    }

    func testTheValuesStayWithinWhatTheSlidersAllow() {
        var s = GestureSettings(tapMaxDuration: 0.6, tapMaxMovement: 0.1, swipeMinDistance: 0.05, pinchMinRatioChange: 0.8)
        s.sensitivity = GestureSensitivity(taps: 2, swipes: 2, pinches: -2)
        let e = s.effective
        XCTAssertLessThanOrEqual(e.tapMaxDuration, 0.6)
        XCTAssertLessThanOrEqual(e.tapMaxMovement, 0.1)
        XCTAssertGreaterThanOrEqual(e.swipeMinDistance, 0.05)
        XCTAssertLessThanOrEqual(e.pinchMinRatioChange, 0.8)
        // A number beyond the slider that a hand-edited file holds is not pulled in by a step that goes the other way.
        var odd = GestureSettings(tapMaxDuration: 0.9)
        odd.sensitivity.taps = -1
        XCTAssertLessThan(odd.effective.tapMaxDuration, 0.9)
        odd.sensitivity.taps = 1
        XCTAssertEqual(odd.effective.tapMaxDuration, 0.9)
    }

    // MARK: - The gesture check

    func testTheGestureCheckListsTheStepsAndTheNumbersInForce() {
        var s = GestureSettings()
        s.sensitivity.swipes = 2
        s.palmRejection = .strong
        s.haptics = .rules
        let environment = GestureCheckEnvironment.make(devices: [], settings: s, preferences: TrackpadPreferences())
        XCTAssertEqual(environment.gestureSettings["swipeMinDistance"], "\(s.effective.swipeMinDistance)")
        XCTAssertTrue(environment.gestureSettings["sensitivity"]?.contains("swipes: 2") == true, environment.gestureSettings["sensitivity"] ?? "")
        XCTAssertEqual(environment.gestureSettings["palmRejection"], "strong")
        XCTAssertEqual(environment.gestureSettings["haptics"], "rules")
    }
}
