import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// Turns with 2-5 fingers through the engine (#86, ADR-0044): the checks are made once at the start, the level
/// follows the fingers, the pointer is never held, and every way out ends the turn. Fakes only: the real pointer,
/// volume and brightness are never touched.
final class TurnEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let pointer = FakePointer()
    private let levels = FakeLevels()
    private let volumeTurn = Trigger.trackpadTurn(fingers: 3)
    private let brightnessTurn = Trigger.trackpadTurn(fingers: 4)
    private let leftEdge = Trigger.trackpadEdgeSlide(edge: .left)
    private static let trackpad = TouchDevice(id: 4, kind: .magicTrackpad, width: 160, height: 115)

    private func makeHarness(timing: Slider.Timing = Slider.Timing(), now: (() -> TimeInterval)? = nil) -> EngineHarness {
        EngineHarness(root: nil, levels: levels, pointer: pointer, sliderTiming: timing, monotonicNow: now)
    }

    override func setUp() {
        super.setUp()
        h = makeHarness()
        engine.start()
        engine.frontApp.bundleID.set("test.front")
        setRules(defaultRules)
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var defaultRules: [Rule] {
        [Rule(name: "Volume", trigger: volumeTurn, actions: [.adjustLevel(level: .volume)]),
         Rule(name: "Brightness", trigger: brightnessTurn, onlyInApps: ["test.front"], actions: [.adjustLevel(level: .brightness)]),
         Rule(name: "Edge", trigger: leftEdge, actions: [.adjustLevel(level: .brightness)])]
    }

    private func setRules(_ rules: [Rule]) {
        for old in engine.ruleFile.rules {
            XCTAssertEqual(engine.execute(.deleteRule(id: old.id), from: .ui), .ok)
        }
        for rule in rules {
            XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        }
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func settle() {
        engine.slider.waitForLevels()
        engine.slider.waitForPointer()
        engine.slider.waitForLevels()
    }

    private func begin(_ trigger: Trigger, device: Int? = 1) -> Bool {
        let began = context.beginContinuous(trigger, device: device)
        settle()
        return began
    }

    private func slide(to progress: Double, device: Int? = 1) {
        context.continuousChanged(device: device, progress: progress)
        settle()
    }

    private func assertEnded(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        settle()
        XCTAssertFalse(engine.slider.isSliding, message, file: file, line: line)
        XCTAssertFalse(pointer.isHeld, message, file: file, line: line)
        XCTAssertEqual(pointer.counts.holds, 0, "a slide never holds the pointer: \(message)", file: file, line: line)
    }

    private func drainMain() {
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    // MARK: - Following, without the pointer

    func testTheLevelFollowsTheFingersAndThePointerIsNeverHeld() {
        levels.set(.volume, 0.4)
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertTrue(engine.slider.isSliding)
        XCTAssertFalse(pointer.isHeld)
        slide(to: 0.1)
        XCTAssertEqual(levels.value(.volume), 0.5, accuracy: 1e-9)
        slide(to: -0.3)
        XCTAssertEqual(levels.value(.volume), 0.1, accuracy: 1e-9)
        slide(to: -2)
        XCTAssertEqual(levels.value(.volume), 0, accuracy: 1e-9, "clamped")
        slide(to: -1.9)
        XCTAssertEqual(levels.value(.volume), 0.1, accuracy: 1e-9, "turning round follows at once")
        context.continuousEnded(device: 1)
        assertEnded("lift")
        XCTAssertEqual(pointer.counts.releases, 0, "nothing was held, nothing is released")
        XCTAssertTrue(levels.writes.allSatisfy { $0.level == .volume && $0.target == 73 })
    }

    /// The edge slide is as before: the pointer is held from the start to the end.
    func testTheEdgeSlideStillHoldsThePointer() {
        XCTAssertTrue(begin(leftEdge))
        XCTAssertTrue(pointer.isHeld)
        context.continuousEnded(device: 1)
        settle()
        XCTAssertFalse(pointer.isHeld)
        XCTAssertEqual(pointer.counts.holds, 1)
        XCTAssertEqual(pointer.counts.releases, 1)
    }

    func testBrightnessSlideAndTheAppFilterAreCheckedOnceAtTheStart() {
        XCTAssertTrue(begin(brightnessTurn))
        engine.frontApp.bundleID.set("other.app")
        slide(to: 0.2)
        XCTAssertEqual(levels.value(.brightness), 0.7, accuracy: 1e-9, "checked once, at the start")
        context.continuousEnded(device: 1)
        assertEnded("lift")
        XCTAssertFalse(begin(brightnessTurn), "the rule works only in test.front")
        XCTAssertTrue(begin(volumeTurn), "the other rule works everywhere")
        context.continuousEnded(device: 1)
        assertEnded("lift")
    }

    func testPausedOffOrNotWellFormedNoStart() {
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertFalse(begin(volumeTurn))
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        setRules([Rule(name: "Off", enabled: false, trigger: volumeTurn, actions: [.adjustLevel(level: .volume)])])
        XCTAssertFalse(begin(volumeTurn))
        setRules([Rule(name: "Odd", trigger: volumeTurn, actions: [.adjustLevel(level: .volume), .hideFrontApp])])
        XCTAssertFalse(begin(volumeTurn), "a level with another action never runs")
        setRules([Rule(name: "Swipe", trigger: .trackpadSwipe(fingers: 3, direction: .up), actions: [.adjustLevel(level: .volume)])])
        XCTAssertFalse(begin(.trackpadSwipe(fingers: 3, direction: .up)), "a level under a discrete trigger never runs")
        assertEnded("nothing began")
        XCTAssertTrue(levels.writes.isEmpty)
    }

    func testOneSlideAtATimeOnAnyTrigger() {
        XCTAssertTrue(begin(volumeTurn, device: 1))
        XCTAssertFalse(begin(leftEdge, device: 2), "an edge slide while a slide runs")
        XCTAssertFalse(begin(volumeTurn, device: 2))
        slide(to: 0.3, device: 2)
        XCTAssertEqual(levels.value(.volume), 0.5, accuracy: 1e-9, "another device's frames count for nothing")
        context.continuousEnded(device: 2)
        settle()
        XCTAssertTrue(engine.slider.isSliding)
        context.continuousEnded(device: 1)
        assertEnded("lift")
    }

    func testRunningATurnRuleByNameDoesNothing() {
        let result = engine.execute(.runRule(name: "Volume"), from: .ui)
        guard case .failed = result else { return XCTFail("\(result)") }
        settle()
        XCTAssertFalse(engine.slider.isSliding)
        XCTAssertTrue(levels.writes.isEmpty)
    }

    func testTriggerRecordingNeverArmsTurns() {
        XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains(volumeTurn))
        XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains(brightnessTurn))
        XCTAssertTrue(TriggerCatalog.listedTrackpadTriggers.contains(volumeTurn), "picked from the list instead")
    }

    // MARK: - Every way out ends the slide

    /// Pausing just as a slide begins: it is refused, or ended by the pause, never left running.
    func testPauseWhileASlideBegins() {
        let context = self.context
        for round in 0..<200 {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInteractive).async {
                _ = context.beginContinuous(self.volumeTurn, device: 1)
                done.signal()
            }
            if round % 2 == 0 { usleep(UInt32(round % 10)) }
            XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
            done.wait()
            XCTAssertFalse(engine.slider.isSliding)
            XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        }
        XCTAssertFalse(engine.slider.begin(level: .volume, device: 1, holdsPointer: false, isPaused: { true }))
        assertEnded("pause")
    }

    func testPauseEnds() {
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        assertEnded("pause")
        slide(to: 0.4)
        XCTAssertTrue(levels.writes.isEmpty, "frames after the end change nothing")
    }

    func testReloadAndRuleChangesEnd() {
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        assertEnded("reload")
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])), from: .ui), .ok)
        assertEnded("a rule saved")
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertEqual(engine.execute(.deleteRule(id: engine.ruleFile.rules[0].id), from: .ui), .ok)
        assertEnded("a rule deleted")
    }

    func testModuleStoppedEnds() {
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
        assertEnded("trackpad module off")
    }

    func testSleepDisplaySleepAndSessionSwitchEnd() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            XCTAssertTrue(begin(volumeTurn), name.rawValue)
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            assertEnded(name.rawValue)
        }
    }

    func testQuitEndsBeforeStopReturns() {
        XCTAssertTrue(begin(volumeTurn))
        engine.stop()
        XCTAssertFalse(engine.slider.isSliding, "ended before stop returns, no settling")
    }

    func testNoTurnBeginsOnceQuitHasEnded() {
        let context = self.context
        engine.stop()
        XCTAssertFalse(context.beginContinuous(volumeTurn, device: 1))
        settle()
        XCTAssertFalse(engine.slider.isSliding)
    }

    /// The module's path with real touch sessions: fingers, a finger landing, a device gone.
    private func slideThroughSessions(_ sessions: TouchSessions, device: Int, until frames: Int = 20) {
        for i in 0..<frames {
            // Three fingers 15 mm from their centre, turning 8 degrees a frame.
            let touches = (0..<3).map { finger -> TouchPoint in
                let angle = (Double(i) * 8 + Double(finger) * 120) * .pi / 180
                return TouchPoint(id: finger, x: 0.5 + 15 * cos(angle) / 160, y: 0.5 + 15 * sin(angle) / 115)
            }
            let frame = TouchFrame(timestamp: Double(i) * 0.01, touches: touches, device: device)
            for event in sessions.processEvents(frame, shouldBegin: { self.context.beginContinuous($0, device: device) }) {
                forward(event, device: device)
            }
        }
        settle()
    }

    private func forward(_ event: GestureEvent, device: Int?) {
        switch event {
        case .changed(_, let progress): context.continuousChanged(device: device, progress: progress)
        case .ended: context.continuousEnded(device: device)
        default: break
        }
    }

    func testAFingerLandingEnds() {
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [volumeTurn], settings: GestureSettings())
        sessions.setDevices([Self.trackpad])
        slideThroughSessions(sessions, device: 4)
        XCTAssertTrue(engine.slider.isSliding)
        let more = (0..<4).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.7) }
        for event in sessions.processEvents(TouchFrame(timestamp: 1, touches: more, device: 4), shouldBegin: { _ in true }) {
            XCTAssertEqual(event, .ended(volumeTurn, reason: .interrupted))
            forward(event, device: 4)
        }
        assertEnded("a finger landed")
    }

    func testTheFirstFingerLeavingEnds() {
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [volumeTurn], settings: GestureSettings())
        sessions.setDevices([Self.trackpad])
        slideThroughSessions(sessions, device: 4)
        XCTAssertTrue(engine.slider.isSliding)
        let two = (0..<2).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.7) }
        for event in sessions.processEvents(TouchFrame(timestamp: 1, touches: two, device: 4), shouldBegin: { _ in true }) {
            XCTAssertEqual(event, .ended(volumeTurn, reason: .lifted))
            forward(event, device: 4)
        }
        assertEnded("a finger lifted")
    }

    func testDeviceGoneEnds() {
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [volumeTurn], settings: GestureSettings())
        sessions.setDevices([Self.trackpad])
        slideThroughSessions(sessions, device: 4)
        XCTAssertTrue(engine.slider.isSliding)
        for (device, event) in sessions.setDevices([]) { forward(event, device: device) }
        assertEnded("device gone")
    }

    // MARK: - The watchdog needs neither frames nor a held pointer

    func testWatchdogEndsASlideWhoseFramesStoppedAndHoldsNothing() {
        h.tearDown()
        h = makeHarness(timing: Slider.Timing(frameTimeout: 0.15, maxDuration: 60, watchdogInterval: 0.05))
        engine.start()
        setRules(defaultRules)
        XCTAssertTrue(begin(volumeTurn))
        XCTAssertTrue(engine.slider.isSliding)
        // No frame, no lift, nothing from the module: only time passes.
        let deadline = Date().addingTimeInterval(5)
        while engine.slider.isSliding && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        assertEnded("watchdog: frames stopped")
        XCTAssertEqual(pointer.kept, 0)
    }

    func testWatchdogEndsASlideThatLastsTooLongAndRenewsNoHold() {
        h.tearDown()
        let clock = SliderClock()
        h = makeHarness(timing: Slider.Timing(frameTimeout: 0.5, maxDuration: 60, watchdogInterval: 3600), now: { clock.now })
        engine.start()
        setRules(defaultRules)
        XCTAssertTrue(begin(volumeTurn))
        for _ in 0..<119 {
            clock.advance(0.5)
            context.continuousChanged(device: 1, progress: 0)
            engine.slider.pointerQueue.sync { engine.slider.checkWatchdog() }
        }
        settle()
        XCTAssertTrue(engine.slider.isSliding, "59.5 s of frames: still sliding")
        XCTAssertEqual(pointer.kept, 0, "no hold to renew")
        clock.advance(0.6)
        context.continuousChanged(device: 1, progress: 0)
        engine.slider.pointerQueue.sync { engine.slider.checkWatchdog() }
        assertEnded("watchdog: too long")
    }

    /// A slide that ended and a new one that began meanwhile: the old one's leftovers on the pointer queue never
    /// end or release the new one's hold.
    func testAnEdgeSlideRightAfterASlideStillHoldsAndIsWatched() {
        h.tearDown()
        let clock = SliderClock()
        h = makeHarness(timing: Slider.Timing(frameTimeout: 0.5, maxDuration: 60, watchdogInterval: 3600), now: { clock.now })
        engine.start()
        setRules(defaultRules)
        for _ in 0..<20 {
            XCTAssertTrue(begin(volumeTurn))
            context.continuousEnded(device: 1)
            XCTAssertTrue(begin(leftEdge))
            XCTAssertTrue(pointer.isHeld)
            engine.slider.pointerQueue.sync { engine.slider.checkWatchdog() }
            settle()
            XCTAssertTrue(pointer.isHeld, "the edge slide's hold survives the check")
            clock.advance(0.1)
            context.continuousEnded(device: 1)
            assertEndedKeepingCounts()
        }
    }

    private func assertEndedKeepingCounts() {
        settle()
        XCTAssertFalse(engine.slider.isSliding)
        XCTAssertFalse(pointer.isHeld)
    }

    // MARK: - The Touch Visualizer hears the end

    func testTheVisualizerLearnsHowATurnEnded() {
        let diagnostics = TouchDiagnostics(settings: GestureSettings())
        diagnostics.configure(realTriggers: [volumeTurn], settings: GestureSettings())
        var real = TouchDiagnostics.Real()
        real.fired = (volumeTurn, .ran(rule: "Volume"))
        real.slide = SlideReadout(trigger: volumeTurn, progress: 0)
        let frame = TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)])
        XCTAssertEqual(diagnostics.observe(frame, real: real).slide?.ended, nil)
        var step = TouchDiagnostics.Real()
        step.slide = SlideReadout(trigger: volumeTurn, progress: 0.42)
        XCTAssertEqual(diagnostics.observe(TouchFrame(timestamp: 0.01, touches: frame.touches), real: step).slide?.progress, 0.42)
        var end = TouchDiagnostics.Real()
        end.slide = SlideReadout(trigger: volumeTurn, progress: 0, ended: .lifted)
        let update = diagnostics.observe(TouchFrame(timestamp: 0.02, touches: []), real: end)
        XCTAssertEqual(update.slide, SlideReadout(trigger: volumeTurn, progress: 0.42, ended: .lifted),
                       "the end keeps the progress the last frame left")
        XCTAssertTrue(update.slide!.sentence.contains("42"))
        XCTAssertNil(diagnostics.slideInterrupted(device: nil), "already ended")
    }
}
