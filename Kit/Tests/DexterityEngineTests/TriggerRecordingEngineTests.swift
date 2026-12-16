import XCTest
import DexterityCore
@testable import DexterityEngine

/// Trigger recording through `Engine.execute` (#5), with fake modules: triggers are fed through the
/// contexts the fakes got, as the real modules do on the input thread.
final class TriggerRecordingEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private var outcomes: [TriggerRecordingOutcome] = []

    private let swipe = Trigger.trackpadSwipe(fingers: 3, direction: .up)
    private let cmdK = Trigger.keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd]))
    private let esc = Trigger.keyboardShortcut(combo: KeyCombo(key: "escape", modifiers: []))
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")

    override func setUp() {
        super.setUp()
        use(EngineHarness())
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func use(_ harness: EngineHarness) {
        h?.tearDown()
        h = harness
        outcomes = []
        harness.engine.onTriggerRecordingFinished = { [weak self] in self?.outcomes.append($0) }
        harness.engine.start()
    }

    private func status() -> EngineStatus {
        guard case .status(let status) = engine.execute(.getStatus, from: .ui) else {
            XCTFail("getStatus did not return status")
            return EngineStatus()
        }
        return status
    }

    private func addRule(_ name: String, _ trigger: Trigger, _ actions: [Action] = [.hideFrontApp]) {
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: name, trigger: trigger, actions: actions)), from: .ui), .ok)
    }

    private func fireTrackpad(_ trigger: Trigger) -> Bool? { h.trackpad.context?.fire(trigger) }

    /// As the keyboard module does: unmatched keys are never reported (ADR-0015).
    private func fireKey(_ trigger: Trigger) -> Bool? { h.keyboard.context?.fire(trigger, reportUnmatched: false) }

    /// Lets the main-thread completion run, then the slot's close on the input thread.
    private func settle() {
        let main = expectation(description: "main queue drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
        engine.inputThread.performSync {}
    }

    /// Waits until everything queued before it has run on the actions queue; returns what ran.
    private func drainActions() -> [Action] {
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        return h.handler.take().filter { $0 != sentinel }
    }

    private func start() {
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        XCTAssertTrue(status().recordingTrigger)
        XCTAssertTrue(h.trackpad.recordingTriggers, "the trackpad arms the recordable set")
    }

    private func assertIdle(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(status().recordingTrigger, file: file, line: line)
        XCTAssertFalse(h.trackpad.recordingTriggers, "back to the rules' triggers", file: file, line: line)
    }

    // MARK: - Recording

    func testRecordsAGestureInsteadOfFiringItsRule() {
        addRule("Swipe rule", swipe)
        start()
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        XCTAssertEqual(outcomes, [.recorded(swipe)])
        XCTAssertEqual(drainActions(), [], "the rule did not fire")
        assertIdle()

        XCTAssertEqual(fireTrackpad(swipe), true, "after recording the rule works again")
        XCTAssertEqual(drainActions(), [.hideFrontApp])
        XCTAssertEqual(outcomes.count, 1)
    }

    func testRecordsEveryTriggerKind() {
        let triggers: [Trigger] = [
            .trackpadTap(fingers: 2),
            .trackpadSwipe(fingers: 5, direction: .left),
            .trackpadPinch(fingers: 4, direction: .inward),
            cmdK
        ]
        for trigger in triggers {
            start()
            let swallowed = trigger.sourceModuleID == "keyboard" ? fireKey(trigger) : fireTrackpad(trigger)
            XCTAssertEqual(swallowed, true)
            settle()
        }
        XCTAssertEqual(outcomes, triggers.map(TriggerRecordingOutcome.recorded))
        assertIdle()
    }

    func testARecordedKeyIsSwallowedAndNeverShown() throws {
        addRule("Key rule", cmdK)
        start()
        XCTAssertEqual(fireKey(cmdK), true, "swallowed: the tap also swallows its auto-repeat")
        settle()
        XCTAssertEqual(outcomes, [.recorded(cmdK)])
        XCTAssertEqual(drainActions(), [])
        // ADR-0015: the key goes only to the callback.
        let shown = status()
        XCTAssertEqual(shown.lastEvent, EngineStatus().lastEvent)
        let json = String(decoding: try JSONEncoder().encode(shown), as: UTF8.self)
        XCTAssertFalse(json.contains("\"k\""), json)
        XCTAssertFalse(json.contains(cmdK.title), json)
    }

    func testPlainEscCancelsAndIsSwallowed() {
        start()
        XCTAssertEqual(fireKey(esc), true)
        settle()
        XCTAssertEqual(outcomes, [.cancelled])
        assertIdle()

        let cmdEsc = Trigger.keyboardShortcut(combo: KeyCombo(key: "escape", modifiers: [.cmd]))
        start()
        XCTAssertEqual(fireKey(cmdEsc), true)
        settle()
        XCTAssertEqual(outcomes, [.cancelled, .recorded(cmdEsc)], "Esc with a modifier is recorded")
    }

    func testFirstTriggerWinsAndNothingFiresUntilTheTrackpadIsRestored() {
        addRule("Swipe rule", swipe)
        start()
        XCTAssertEqual(fireTrackpad(.trackpadTap(fingers: 3)), true)
        // Before the main thread and the input thread caught up: the slot is closing.
        XCTAssertEqual(fireTrackpad(swipe), false, "the rest of the gesture fires nothing")
        XCTAssertEqual(fireKey(cmdK), false, "a key goes on as usual: no rule, not swallowed")
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .ui), .ok)
        settle()
        XCTAssertEqual(outcomes, [.recorded(.trackpadTap(fingers: 3))], "exactly one outcome")
        XCTAssertEqual(drainActions(), [])
        assertIdle()
    }

    func testRecordsWhilePausedWhenTheFrontAppIsExcludedAndWhenARuleUsesTheTrigger() {
        addRule("Swipe rule", swipe)
        var settings = engine.settings
        settings.excludedApps = ["test.excluded"]
        h.store.save(settings)
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        engine.frontApp.bundleID.set("test.excluded")
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)

        start()
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        XCTAssertEqual(outcomes, [.recorded(swipe)])
        XCTAssertEqual(drainActions(), [])
        XCTAssertEqual(fireTrackpad(swipe), false, "still paused afterwards")
    }

    // MARK: - Ending

    func testCancel() {
        start()
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .ui), .ok)
        XCTAssertEqual(outcomes, [.cancelled], "reported before execute returns")
        assertIdle()
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .ui), .ok, "cancelling nothing is fine")
        settle()
        XCTAssertEqual(outcomes, [.cancelled])

        addRule("Swipe rule", swipe)
        XCTAssertEqual(fireTrackpad(swipe), true)
        XCTAssertEqual(drainActions(), [.hideFrontApp])
    }

    func testTimesOut() {
        use(EngineHarness(triggerRecordingTimeout: 0.05))
        let finished = expectation(description: "timed out")
        engine.onTriggerRecordingFinished = { [weak self] in
            self?.outcomes.append($0)
            finished.fulfill()
        }
        start()
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(outcomes, [.timedOut])
        assertIdle()
    }

    func testTimeoutDoesNotEndARecordingThatAlreadyEnded() {
        use(EngineHarness(triggerRecordingTimeout: 0.05))
        start()
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        let late = expectation(description: "past the timeout")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { late.fulfill() }
        wait(for: [late], timeout: 10)
        XCTAssertEqual(outcomes, [.recorded(swipe)])
    }

    func testDefaultTimeoutIsTenSeconds() {
        XCTAssertEqual(EngineDependencies.live.triggerRecordingTimeout, 10)
        XCTAssertEqual(TriggerRecording.defaultTimeout, 10)
    }

    func testStartingAgainRestartsCleanly() {
        start()
        start()
        XCTAssertEqual(outcomes, [.cancelled], "the first recording is reported as cancelled")
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        XCTAssertEqual(outcomes, [.cancelled, .recorded(swipe)])
        assertIdle()
    }

    func testFailsWhenNoInputModuleRuns() {
        engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui)
        engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui)
        XCTAssertEqual(
            engine.execute(.startTriggerRecording, from: .ui),
            .failed(message: "Neither the trackpad nor the keyboard module is running")
        )
        XCTAssertFalse(status().recordingTrigger)
        XCTAssertEqual(outcomes, [])
    }

    func testKeyboardAloneIsEnough() {
        engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui)
        start()
        XCTAssertEqual(fireKey(cmdK), true)
        settle()
        XCTAssertEqual(outcomes, [.recorded(cmdK)])
        assertIdle()
    }

    func testStoppingTheLastInputModuleCancels() {
        start()
        engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui)
        XCTAssertEqual(outcomes, [], "the trackpad still listens")
        engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui)
        XCTAssertEqual(outcomes, [.cancelled])
        assertIdle()
    }

    func testConfigReloadKeepsRecordingAndDoesNotLeaveTheTrackpadStuck() {
        start()
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertTrue(status().recordingTrigger)
        XCTAssertTrue(h.trackpad.recordingTriggers)
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        XCTAssertEqual(outcomes, [.recorded(swipe)])
        assertIdle()
    }

    func testEngineStopCancels() {
        start()
        engine.stop()
        XCTAssertEqual(outcomes, [.cancelled])
        XCTAssertFalse(h.trackpad.recordingTriggers)
        XCTAssertFalse(engine.status.recordingTrigger)
    }

    // MARK: - Ordering and re-entrancy (review of #16)

    func testAnOutcomeFromTheInputThreadIsReportedBeforeARestart() {
        start()
        XCTAssertEqual(fireTrackpad(swipe), true) // claimed; its report is queued on main
        // Main has not drained its queue yet when the next recording starts.
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        XCTAssertEqual(outcomes, [.recorded(swipe)], "recording 1 is reported before recording 2 begins")
        settle() // the queued report finds nothing
        XCTAssertEqual(outcomes, [.recorded(swipe)])
        XCTAssertTrue(status().recordingTrigger, "recording 2 is still on")
        XCTAssertTrue(h.trackpad.recordingTriggers, "and the trackpad still armed for it")
        XCTAssertEqual(fireTrackpad(.trackpadTap(fingers: 4)), true)
        settle()
        XCTAssertEqual(outcomes, [.recorded(swipe), .recorded(.trackpadTap(fingers: 4))])
        assertIdle()
    }

    func testStopRightAfterATriggerReportsIt() {
        start()
        XCTAssertEqual(fireTrackpad(swipe), true) // claimed; its report is queued on main
        var runningDuringReport: [Bool] = []
        engine.onTriggerRecordingFinished = { [weak self] outcome in
            guard let self else { return }
            self.outcomes.append(outcome)
            runningDuringReport = [self.h.trackpad.isRunning, self.h.keyboard.isRunning]
            // A callback cannot start a recording that stop() would orphan.
            XCTAssertEqual(
                self.engine.execute(.startTriggerRecording, from: .ui),
                .failed(message: "Neither the trackpad nor the keyboard module is running")
            )
        }
        engine.stop()
        XCTAssertEqual(outcomes, [.recorded(swipe)])
        XCTAssertEqual(runningDuringReport, [false, false], "reported after the modules stopped")
        XCTAssertFalse(engine.status.recordingTrigger)
        XCTAssertFalse(h.trackpad.recordingTriggers)
        let main = expectation(description: "queued report ran")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
        XCTAssertEqual(outcomes, [.recorded(swipe)], "exactly once")
    }

    func testACallbackThatStartsARecordingDuringARestartKeepsIt() {
        start()
        var restarted = false
        engine.onTriggerRecordingFinished = { [weak self] outcome in
            guard let self else { return }
            self.outcomes.append(outcome)
            if !restarted {
                restarted = true
                XCTAssertEqual(self.engine.execute(.startTriggerRecording, from: .ui), .ok)
            }
        }
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        XCTAssertEqual(outcomes, [.cancelled], "the first recording, once")
        XCTAssertTrue(status().recordingTrigger)
        XCTAssertTrue(h.trackpad.recordingTriggers)
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        XCTAssertEqual(outcomes, [.cancelled, .recorded(swipe)], "one recording is active, none lost")
        assertIdle()
    }

    func testACallbackMayStartTheNextRecording() {
        engine.onTriggerRecordingFinished = { [weak self] outcome in
            guard let self else { return }
            self.outcomes.append(outcome)
            if self.outcomes.count == 1 {
                XCTAssertEqual(self.engine.execute(.startTriggerRecording, from: .ui), .ok)
            }
        }
        start()
        XCTAssertEqual(fireTrackpad(swipe), true)
        settle()
        XCTAssertTrue(status().recordingTrigger, "the callback's recording is on")
        XCTAssertTrue(h.trackpad.recordingTriggers, "and the trackpad armed for it")
        XCTAssertEqual(fireKey(cmdK), true)
        settle()
        XCTAssertEqual(outcomes, [.recorded(swipe), .recorded(cmdK)])
        assertIdle()
    }

    func testStatusRefreshKeepsTheRecordingFlag() {
        var published: [Bool] = []
        engine.onStatusChange = { published.append($0.recordingTrigger) }
        start()
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok) // refreshes status
        XCTAssertEqual(published.last, true)
        let before = published.count
        XCTAssertTrue(status().recordingTrigger)
        XCTAssertEqual(published.count, before, "getStatus is a pure read")
    }

    // MARK: - Transport policy (ADR-0016, ADR-0015)

    func testPolicyOnEveryTransport() {
        guard case .denied = engine.execute(.startTriggerRecording, from: .http) else {
            return XCTFail("http must not read the next key press")
        }
        guard case .denied = engine.execute(.startTriggerRecording, from: .url) else {
            return XCTFail("a link must not start recording")
        }
        XCTAssertFalse(status().recordingTrigger)
        XCTAssertFalse(h.trackpad.recordingTriggers)

        XCTAssertEqual(
            engine.execute(.startTriggerRecording, from: .mcp),
            .needsConfirmation(summary: Command.startTriggerRecording.summary)
        )
        XCTAssertFalse(status().recordingTrigger, "nothing before the user says yes")
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .mcp, confirmed: true), .ok)
        XCTAssertTrue(status().recordingTrigger)
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .http), .ok, "anyone may stop it")

        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .cli), .ok)
        guard case .denied = engine.execute(.cancelTriggerRecording, from: .url) else {
            return XCTFail("url may only run rules")
        }
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .mcp), .needsConfirmation(summary: "Cancel trigger recording"))
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .cli), .ok)
        XCTAssertEqual(outcomes, [.cancelled, .cancelled])
    }
}
