import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// Spreads with 2-5 fingers through the engine (#91, ADR-0044): the checks are made once at the start, the level
/// follows the fingers, the pointer is never held, and every way out ends the spread. Fakes only: the real pointer,
/// volume and brightness are never touched.
final class SpreadEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let pointer = FakePointer()
    private let levels = FakeLevels()
    private let volumeSpread = Trigger.trackpadSpread(fingers: 3)
    private let brightnessSpread = Trigger.trackpadSpread(fingers: 4)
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
        [Rule(name: "Volume", trigger: volumeSpread, actions: [.adjustLevel(level: .volume)]),
         Rule(name: "Brightness", trigger: brightnessSpread, onlyInApps: ["test.front"], actions: [.adjustLevel(level: .brightness)]),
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
        XCTAssertTrue(begin(volumeSpread))
        XCTAssertTrue(engine.slider.isSliding)
        XCTAssertFalse(pointer.isHeld)
        slide(to: 0.1)
        XCTAssertEqual(levels.value(.volume), 0.5, accuracy: 1e-9)
        slide(to: -0.3)
        XCTAssertEqual(levels.value(.volume), 0.1, accuracy: 1e-9)
        slide(to: -2)
        XCTAssertEqual(levels.value(.volume), 0, accuracy: 1e-9, "clamped")
        slide(to: -1.9)
        XCTAssertEqual(levels.value(.volume), 0.1, accuracy: 1e-9, "coming back follows at once")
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
        XCTAssertTrue(begin(brightnessSpread))
        engine.frontApp.bundleID.set("other.app")
        slide(to: 0.2)
        XCTAssertEqual(levels.value(.brightness), 0.7, accuracy: 1e-9, "checked once, at the start")
        context.continuousEnded(device: 1)
        assertEnded("lift")
        XCTAssertFalse(begin(brightnessSpread), "the rule works only in test.front")
        XCTAssertTrue(begin(volumeSpread), "the other rule works everywhere")
        context.continuousEnded(device: 1)
        assertEnded("lift")
    }

    func testPausedOffOrNotWellFormedNoStart() {
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertFalse(begin(volumeSpread))
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        setRules([Rule(name: "Off", enabled: false, trigger: volumeSpread, actions: [.adjustLevel(level: .volume)])])
        XCTAssertFalse(begin(volumeSpread))
        setRules([Rule(name: "Odd", trigger: volumeSpread, actions: [.adjustLevel(level: .volume), .hideFrontApp])])
        XCTAssertFalse(begin(volumeSpread), "a level with another action never runs")
        setRules([Rule(name: "Swipe", trigger: .trackpadSwipe(fingers: 3, direction: .up), actions: [.adjustLevel(level: .volume)])])
        XCTAssertFalse(begin(.trackpadSwipe(fingers: 3, direction: .up)), "a level under a discrete trigger never runs")
        assertEnded("nothing began")
        XCTAssertTrue(levels.writes.isEmpty)
    }

    func testOneSlideAtATimeOnAnyTrigger() {
        XCTAssertTrue(begin(volumeSpread, device: 1))
        XCTAssertFalse(begin(leftEdge, device: 2), "an edge slide while a slide runs")
        XCTAssertFalse(begin(volumeSpread, device: 2))
        slide(to: 0.3, device: 2)
        XCTAssertEqual(levels.value(.volume), 0.5, accuracy: 1e-9, "another device's frames count for nothing")
        context.continuousEnded(device: 2)
        settle()
        XCTAssertTrue(engine.slider.isSliding)
        context.continuousEnded(device: 1)
        assertEnded("lift")
    }

    func testRunningASpreadRuleByNameDoesNothing() {
        let result = engine.execute(.runRule(name: "Volume"), from: .ui)
        guard case .failed = result else { return XCTFail("\(result)") }
        settle()
        XCTAssertFalse(engine.slider.isSliding)
        XCTAssertTrue(levels.writes.isEmpty)
    }

    func testTriggerRecordingNeverArmsSpreads() {
        XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains(volumeSpread))
        XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains(brightnessSpread))
        XCTAssertTrue(TriggerCatalog.listedTrackpadTriggers.contains(volumeSpread), "picked from the list instead")
    }

    // MARK: - Every way out ends the slide

    /// Pausing just as a slide begins: it is refused, or ended by the pause, never left running.
    func testPauseWhileASlideBegins() {
        let context = self.context
        for round in 0..<200 {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInteractive).async {
                _ = context.beginContinuous(self.volumeSpread, device: 1)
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
        XCTAssertTrue(begin(volumeSpread))
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        assertEnded("pause")
        slide(to: 0.4)
        XCTAssertTrue(levels.writes.isEmpty, "frames after the end change nothing")
    }

    func testReloadAndRuleChangesEnd() {
        XCTAssertTrue(begin(volumeSpread))
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        assertEnded("reload")
        XCTAssertTrue(begin(volumeSpread))
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])), from: .ui), .ok)
        assertEnded("a rule saved")
        XCTAssertTrue(begin(volumeSpread))
        XCTAssertEqual(engine.execute(.deleteRule(id: engine.ruleFile.rules[0].id), from: .ui), .ok)
        assertEnded("a rule deleted")
    }

    func testModuleStoppedEnds() {
        XCTAssertTrue(begin(volumeSpread))
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
        assertEnded("trackpad module off")
    }

    func testSleepDisplaySleepAndSessionSwitchEnd() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            XCTAssertTrue(begin(volumeSpread), name.rawValue)
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            assertEnded(name.rawValue)
        }
    }

    func testQuitEndsBeforeStopReturns() {
        XCTAssertTrue(begin(volumeSpread))
        engine.stop()
        XCTAssertFalse(engine.slider.isSliding, "ended before stop returns, no settling")
    }

    func testNoSpreadBeginsOnceQuitHasEnded() {
        let context = self.context
        engine.stop()
        XCTAssertFalse(context.beginContinuous(volumeSpread, device: 1))
        settle()
        XCTAssertFalse(engine.slider.isSliding)
    }

    /// The module's path with real touch sessions: fingers, a finger landing, a device gone.
    private func slideThroughSessions(_ sessions: TouchSessions, device: Int, until frames: Int = 20) {
        for i in 0..<frames {
            // Three fingers 15 mm from their centre, going 0.8 mm further out every frame: apart.
            let radius = 15 + Double(i) * 0.8
            let touches = (0..<3).map { finger -> TouchPoint in
                let angle = Double(finger) * 120 * Double.pi / 180
                return TouchPoint(id: finger, x: 0.5 + radius * cos(angle) / 160, y: 0.5 + radius * sin(angle) / 115)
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
        sessions.configure(activeTriggers: [volumeSpread], settings: GestureSettings())
        sessions.setDevices([Self.trackpad])
        slideThroughSessions(sessions, device: 4)
        XCTAssertTrue(engine.slider.isSliding)
        let more = (0..<4).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.7) }
        for event in sessions.processEvents(TouchFrame(timestamp: 1, touches: more, device: 4), shouldBegin: { _ in true }) {
            XCTAssertEqual(event, .ended(volumeSpread, reason: .interrupted))
            forward(event, device: 4)
        }
        assertEnded("a finger landed")
    }

    func testTheFirstFingerLeavingEnds() {
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [volumeSpread], settings: GestureSettings())
        sessions.setDevices([Self.trackpad])
        slideThroughSessions(sessions, device: 4)
        XCTAssertTrue(engine.slider.isSliding)
        let two = (0..<2).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.7) }
        for event in sessions.processEvents(TouchFrame(timestamp: 1, touches: two, device: 4), shouldBegin: { _ in true }) {
            XCTAssertEqual(event, .ended(volumeSpread, reason: .lifted))
            forward(event, device: 4)
        }
        assertEnded("a finger lifted")
    }

    func testDeviceGoneEnds() {
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [volumeSpread], settings: GestureSettings())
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
        XCTAssertTrue(begin(volumeSpread))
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
        XCTAssertTrue(begin(volumeSpread))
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
            XCTAssertTrue(begin(volumeSpread))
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

    func testTheVisualizerLearnsHowASpreadEnded() {
        let diagnostics = TouchDiagnostics(settings: GestureSettings())
        diagnostics.configure(realTriggers: [volumeSpread], settings: GestureSettings())
        var real = TouchDiagnostics.Real()
        real.fired = (volumeSpread, .ran(rule: "Volume"))
        real.slide = SlideReadout(trigger: volumeSpread, progress: 0)
        let frame = TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)])
        XCTAssertEqual(diagnostics.observe(frame, real: real).slide?.ended, nil)
        var step = TouchDiagnostics.Real()
        step.slide = SlideReadout(trigger: volumeSpread, progress: 0.42)
        XCTAssertEqual(diagnostics.observe(TouchFrame(timestamp: 0.01, touches: frame.touches), real: step).slide?.progress, 0.42)
        var end = TouchDiagnostics.Real()
        end.slide = SlideReadout(trigger: volumeSpread, progress: 0, ended: .lifted)
        let update = diagnostics.observe(TouchFrame(timestamp: 0.02, touches: []), real: end)
        XCTAssertEqual(update.slide, SlideReadout(trigger: volumeSpread, progress: 0.42, ended: .lifted),
                       "the end keeps the progress the last frame left")
        XCTAssertTrue(update.slide!.sentence.contains("42"))
        XCTAssertNil(diagnostics.slideInterrupted(device: nil), "already ended")
    }
}

/// Switching windows on a spread (#91, ADR-0044): any continuous trigger may carry `switchWindows`. The panel lies
/// along the width, a lift picks, every other end cancels, and the pointer is never held. Fakes only: no real window
/// is listed or raised, no real level or pointer touched.
final class SpreadWindowsEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let pointer = FakePointer()
    private let levels = FakeLevels()
    private let list = FakeWindowList()
    private var clock = SliderClock()
    private var states: [WindowSwitchPanelState] = []
    private let spreading = Trigger.trackpadSpread(fingers: 3)
    private static let trackpad = TouchDevice(id: 4, kind: .magicTrackpad, width: 160, height: 115)

    private func makeHarness() -> EngineHarness {
        let clock = self.clock
        return EngineHarness(levels: levels, pointer: pointer, windowList: list,
                             sliderTiming: Slider.Timing(watchdogInterval: 3600), monotonicNow: { clock.now })
    }

    override func setUp() {
        super.setUp()
        list.defaultEntries = FakeWindowList.windows(5)
        h = makeHarness()
        start()
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private func start() {
        states = []
        engine.onWindowSwitch = { [unowned self] in states.append($0) }
        engine.start()
        engine.frontApp.bundleID.set("test.front")
        for old in engine.ruleFile.rules {
            XCTAssertEqual(engine.execute(.deleteRule(id: old.id), from: .ui), .ok)
        }
        let rule = Rule(name: "Spread", trigger: spreading, actions: [.switchWindows(style: .windows, pick: .lift)])
        XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func drainMain() {
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    private func settle() {
        engine.slider.listQueue.sync(flags: .barrier) {}
        engine.slider.waitForPointer()
        engine.slider.waitForLevels()
        drainMain()
        engine.slider.waitForWindows()
        drainMain()
    }

    private func begin(device: Int? = 1) -> Bool {
        let began = context.beginContinuous(spreading, device: device)
        settle()
        return began
    }

    private func move(to progress: Double, device: Int? = 1) {
        context.continuousChanged(device: device, progress: progress)
        settle()
    }

    private var selected: Int? {
        if case .open(_, let index, _)? = states.last { return index }
        return nil
    }

    private func assertCancelled(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        settle()
        XCTAssertEqual(states.last, .closed, message, file: file, line: line)
        XCTAssertEqual(states.filter { $0 == .closed }.count, 1, "\(message): closed once", file: file, line: line)
        XCTAssertFalse(engine.slider.isSliding, message, file: file, line: line)
        XCTAssertTrue(list.raised.isEmpty, "\(message): nothing raised", file: file, line: line)
        XCTAssertEqual(pointer.counts.holds, 0, "\(message): the pointer was never held", file: file, line: line)
        XCTAssertFalse(pointer.isHeld, message, file: file, line: line)
    }

    /// Apart is later in the list, together goes back; the panel lies along the width; lifting picks; no pointer.
    func testTheSelectionFollowsTheSpreadAndALiftPicks() {
        XCTAssertTrue(begin())
        XCTAssertEqual(states, [.open(windows: list.defaultEntries, selected: 0, axis: .horizontal)])
        XCTAssertFalse(pointer.isHeld)
        move(to: 0.125)
        XCTAssertEqual(selected, 1)
        move(to: 0.25)
        XCTAssertEqual(selected, 2)
        move(to: 0.1)
        XCTAssertEqual(selected, 1, "together: back")
        move(to: 0.25)
        XCTAssertTrue(list.raised.isEmpty, "nothing is picked while the fingers go on")
        context.continuousEnded(device: 1, reason: .lifted)
        settle()
        XCTAssertEqual(states.last, .closed)
        XCTAssertEqual(list.raised, [list.defaultEntries[2]])
        XCTAssertEqual(pointer.counts.holds, 0)
        XCTAssertTrue(levels.writes.isEmpty, "no level is touched")
    }

    func testEveryEndThatIsNotALiftCancelsOnceAndHoldsNothing() {
        let ends: [(String, () -> Void)] = [
            ("a finger landed or replaced", { self.context.continuousEnded(device: 1, reason: .interrupted) }),
            ("device gone, reset or reconfiguration", { self.context.continuousEnded(device: 1) }),
            ("pause", { XCTAssertEqual(self.engine.execute(.setPaused(paused: true), from: .ui), .ok) }),
            ("rules reloaded", { XCTAssertEqual(self.engine.execute(.reloadConfig, from: .ui), .ok) }),
            ("rules changed", {
                XCTAssertEqual(self.engine.execute(.upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])), from: .ui), .ok)
            }),
            ("module stopped", {
                XCTAssertEqual(self.engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
            }),
            ("system sleep", { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil) }),
            ("display sleep", { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil) }),
            ("session switch", { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil) }),
            ("quit", { self.engine.stop() }),
            ("watchdog", {
                self.clock.advance(0.6)
                self.engine.slider.pointerQueue.sync { self.engine.slider.checkWatchdog() }
            })
        ]
        for (name, end) in ends {
            h.tearDown()
            clock = SliderClock()
            list.defaultEntries = FakeWindowList.windows(5)
            h = makeHarness()
            start()
            XCTAssertTrue(begin(), name)
            move(to: 0.25)
            XCTAssertEqual(selected, 2, name)
            end()
            assertCancelled(name)
            context.continuousChanged(device: 1, progress: 0.5)
            context.continuousEnded(device: 1, reason: .lifted)
            settle()
            XCTAssertTrue(list.raised.isEmpty, "\(name): a lift after the end picks nothing")
        }
    }

    /// The module's path with real touch sessions: the first finger leaving picks, a finger landing or a replaced
    /// one, and a device gone, cancel.
    private func sessions(_ lastFrame: ((Int) -> TouchFrame)?) -> TouchSessions {
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [spreading], settings: GestureSettings())
        sessions.setDevices([Self.trackpad])
        for i in 0..<20 {
            let radius = 15 + Double(i) * 0.8
            let touches = (0..<3).map { finger -> TouchPoint in
                let angle = Double(finger) * 120 * Double.pi / 180
                return TouchPoint(id: finger, x: 0.5 + radius * cos(angle) / 160, y: 0.5 + radius * sin(angle) / 115)
            }
            let frame = TouchFrame(timestamp: Double(i) * 0.01, touches: touches, device: 4)
            for event in sessions.processEvents(frame, shouldBegin: { self.context.beginContinuous($0, device: 4) }) { forward(event) }
        }
        settle()
        return sessions
    }

    private func forward(_ event: GestureEvent) {
        switch event {
        case .changed(_, let progress): context.continuousChanged(device: 4, progress: progress)
        case .ended(_, let reason): context.continuousEnded(device: 4, reason: reason)
        default: break
        }
    }

    func testTheFirstFingerLeavingPicks() {
        let s = sessions(nil)
        XCTAssertTrue(engine.slider.isSliding)
        XCTAssertNotNil(selected)
        let two = (0..<2).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.7) }
        for event in s.processEvents(TouchFrame(timestamp: 1, touches: two, device: 4), shouldBegin: { _ in true }) {
            XCTAssertEqual(event, .ended(spreading, reason: .lifted))
            forward(event)
        }
        settle()
        XCTAssertEqual(states.last, .closed)
        XCTAssertEqual(list.raised.count, 1, "lifting picks the selected window")
        XCTAssertEqual(pointer.counts.holds, 0)
    }

    func testAFingerLandingCancels() {
        let s = sessions(nil)
        XCTAssertTrue(engine.slider.isSliding)
        let more = (0..<4).map { TouchPoint(id: $0, x: 0.4 + Double($0) * 0.05, y: 0.7) }
        for event in s.processEvents(TouchFrame(timestamp: 1, touches: more, device: 4), shouldBegin: { _ in true }) {
            XCTAssertEqual(event, .ended(spreading, reason: .interrupted))
            forward(event)
        }
        assertCancelled("a finger landed")
    }

    func testADeviceGoneCancels() {
        let s = sessions(nil)
        XCTAssertTrue(engine.slider.isSliding)
        for (_, event) in s.setDevices([]) { forward(event) }
        assertCancelled("device gone")
    }
}
