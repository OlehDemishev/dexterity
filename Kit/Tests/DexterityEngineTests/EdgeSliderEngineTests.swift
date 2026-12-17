import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// A pointer that only counts. Called on the slider's pointer queue.
final class FakePointer: PointerHolding {
    private let lock = NSLock()
    private var holds = 0
    private var releases = 0
    private var held = false

    func hold() { lock.lock(); holds += 1; held = true; lock.unlock() }
    func release() { lock.lock(); releases += 1; held = false; lock.unlock() }

    var isHeld: Bool { lock.lock(); defer { lock.unlock() }; return held }
    var counts: (holds: Int, releases: Int) { lock.lock(); defer { lock.unlock() }; return (holds, releases) }
}

/// Levels in memory. Called on the levels queue (and on main for `listSystemLevels`).
final class FakeLevels: SystemLevelAccess {
    struct Write: Equatable {
        var level: SystemLevel
        var value: Double
        var target: UInt32
        var unmute: Bool
    }

    private let lock = NSLock()
    private var values: [SystemLevel: Double] = [.brightness: 0.5, .volume: 0.5]
    private var muted = false
    private var targets: [SystemLevel: UInt32?] = [.brightness: 1, .volume: 73]
    private var log: [Write] = []
    /// When set, the first write waits for it: lets a test pile up frames behind a slow write.
    var gate: DispatchSemaphore? {
        get { lock.lock(); defer { lock.unlock() }; return writeGate }
        set { lock.lock(); writeGate = newValue; lock.unlock() }
    }
    private var writeGate: DispatchSemaphore?
    private var readCount = 0
    var reads: Int { lock.lock(); defer { lock.unlock() }; return readCount }
    /// An output whose mute macOS cannot change.
    var muteIsFixed = false
    /// False: the target exists, but its level cannot be changed (sound over DisplayPort).
    var adjustable = true

    func set(_ level: SystemLevel, _ value: Double) { lock.lock(); values[level] = value; lock.unlock() }
    func setMuted(_ value: Bool) { lock.lock(); muted = value; lock.unlock() }
    func setTarget(_ level: SystemLevel, _ target: UInt32?) { lock.lock(); targets[level] = target; lock.unlock() }
    func value(_ level: SystemLevel) -> Double { lock.lock(); defer { lock.unlock() }; return values[level] ?? 0 }
    var isMuted: Bool { lock.lock(); defer { lock.unlock() }; return muted }
    var writes: [Write] { lock.lock(); defer { lock.unlock() }; return log }

    func read(_ level: SystemLevel) -> LevelReading {
        lock.lock()
        defer { lock.unlock() }
        readCount += 1
        guard adjustable, let target = targets[level] ?? nil else {
            return .unavailable(level == .brightness ? .noAdjustableDisplay : .noVolumeControl)
        }
        return .available(value: values[level] ?? 0, muted: level == .volume && muted, target: target)
    }

    func target(of level: SystemLevel) -> UInt32? {
        lock.lock()
        defer { lock.unlock() }
        return targets[level] ?? nil
    }

    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool {
        if let gate {
            self.gate = nil
            gate.wait()
        }
        lock.lock()
        defer { lock.unlock() }
        log.append(Write(level: level, value: value, target: target, unmute: unmute))
        values[level] = value
        if unmute, !muteIsFixed { muted = false }
        return true
    }
}

/// Edge slides through the engine (#65, ADR-0036): checks once at the start, the level follows, the
/// pointer is held from the start to the end and released on every way out. Fakes only: the real
/// pointer, volume and brightness are never touched.
final class EdgeSliderEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let pointer = FakePointer()
    private let levels = FakeLevels()
    private let leftEdge = Trigger.trackpadEdgeSlide(edge: .left)
    private let rightEdge = Trigger.trackpadEdgeSlide(edge: .right)

    private func makeHarness(root: URL? = nil, timing: LevelSlider.Timing = LevelSlider.Timing(),
                             now: (() -> TimeInterval)? = nil) -> EngineHarness {
        EngineHarness(root: root, levels: levels, pointer: pointer, sliderTiming: timing, monotonicNow: now)
    }

    override func setUp() {
        super.setUp()
        h = makeHarness()
        engine.start()
        engine.frontApp.bundleID.set("test.front")
        setRules([
            Rule(name: "Brightness", trigger: leftEdge, actions: [.adjustLevel(level: .brightness)]),
            Rule(name: "Volume", trigger: rightEdge, onlyInApps: ["test.front"], actions: [.adjustLevel(level: .volume)])
        ])
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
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
    private var marker: URL { h.store.pointerHoldMarkerURL }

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

    private func assertReleased(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        settle()
        XCTAssertFalse(pointer.isHeld, message, file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "marker gone: \(message)", file: file, line: line)
        XCTAssertFalse(engine.slider.isSliding, message, file: file, line: line)
    }

    // MARK: - Following

    func testTheLevelFollowsRelativeToTheStartAndThePointerIsHeldMeanwhile() {
        levels.set(.brightness, 0.4)
        XCTAssertTrue(begin(leftEdge))
        XCTAssertTrue(pointer.isHeld)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "the marker says the pointer is held")
        slide(to: 0.1)
        XCTAssertEqual(levels.value(.brightness), 0.5, accuracy: 1e-9)
        slide(to: -0.3)
        XCTAssertEqual(levels.value(.brightness), 0.1, accuracy: 1e-9)
        context.continuousEnded(device: 1)
        assertReleased("lift")
        XCTAssertEqual(pointer.counts.holds, 1)
        XCTAssertEqual(pointer.counts.releases, 1)
        XCTAssertTrue(levels.writes.allSatisfy { $0.level == .brightness && $0.target == 1 })
    }

    func testClampsAtBothEndsAndTurnsRoundAtOnce() {
        levels.set(.brightness, 0.9)
        XCTAssertTrue(begin(leftEdge))
        slide(to: 0.5)
        XCTAssertEqual(levels.value(.brightness), 1, accuracy: 1e-9)
        slide(to: 0.45)
        XCTAssertEqual(levels.value(.brightness), 0.95, accuracy: 1e-9, "down at once from the top")
        slide(to: -1.5)
        XCTAssertEqual(levels.value(.brightness), 0, accuracy: 1e-9)
        slide(to: -1.4)
        XCTAssertEqual(levels.value(.brightness), 0.1, accuracy: 1e-9, "up at once from the bottom")
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    func testFramesPileUpIntoOneWriteOfTheNewestValue() {
        levels.set(.brightness, 0.2)
        let gate = DispatchSemaphore(value: 0)
        levels.gate = gate
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        context.continuousChanged(device: 1, progress: 0.01)
        Thread.sleep(forTimeInterval: 0.1)  // the first write now waits at the gate
        for i in 2...200 {
            context.continuousChanged(device: 1, progress: Double(i) * 0.002)
        }
        gate.signal()
        settle()
        XCTAssertEqual(levels.writes.count, 2, "the blocked write, then one with everything since")
        XCTAssertEqual(levels.value(.brightness), 0.6, accuracy: 1e-9)
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    func testRaisingTheVolumeUnmutesLoweringDoesNot() {
        levels.set(.volume, 0.3)
        levels.setMuted(true)
        XCTAssertTrue(begin(rightEdge))
        slide(to: -0.1)
        XCTAssertTrue(levels.isMuted)
        XCTAssertEqual(levels.writes.last?.unmute, false)
        slide(to: 0.1)
        XCTAssertFalse(levels.isMuted)
        XCTAssertEqual(levels.writes.last?.unmute, true)
        XCTAssertEqual(levels.value(.volume), 0.4, accuracy: 1e-9)
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    func testSlidingUpAtFullVolumeUnmutesToo() {
        levels.set(.volume, 1)
        levels.setMuted(true)
        XCTAssertTrue(begin(rightEdge))
        slide(to: 0.1)
        XCTAssertFalse(levels.isMuted)
        XCTAssertEqual(levels.value(.volume), 1)
        XCTAssertEqual(levels.writes.count, 1)
        slide(to: 0.2)
        XCTAssertEqual(levels.writes.count, 1, "nothing left to change")
    }

    func testAnOutputThatStaysMutedIsShownMuted() {
        levels.set(.volume, 0.3)
        levels.setMuted(true)
        levels.muteIsFixed = true
        var shown: [LevelIndicator] = []
        engine.onLevelIndicator = { shown.append($0) }
        XCTAssertTrue(begin(rightEdge))
        slide(to: 0.1)
        drainMain()
        XCTAssertEqual(shown.last?.muted, true)
    }

    /// Sound over DisplayPort: the output is there, its volume is not. It is read once, not on every frame.
    func testAnOutputWithoutVolumeIsReadOnce() {
        levels.adjustable = false
        let before = levels.reads
        XCTAssertTrue(begin(rightEdge))
        for i in 1...20 { slide(to: Double(i) * 0.01) }
        XCTAssertEqual(levels.reads - before, 1)
        XCTAssertTrue(levels.writes.isEmpty)
    }

    func testAnotherOutputMidSlideGoesOnFromItsLevel() {
        levels.set(.volume, 0.5)
        XCTAssertTrue(begin(rightEdge))
        slide(to: 0.1)
        XCTAssertEqual(levels.value(.volume), 0.6, accuracy: 1e-9)
        // Headphones: another device, at its own level.
        levels.setTarget(.volume, 99)
        levels.set(.volume, 0.2)
        slide(to: 0.15)
        XCTAssertEqual(levels.writes.last, FakeLevels.Write(level: .volume, value: 0.25, target: 99, unmute: false))
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    func testALevelMacOSCannotChangeIsSaidNotPretended() {
        levels.setTarget(.brightness, nil)
        var shown: [LevelIndicator] = []
        engine.onLevelIndicator = { shown.append($0) }
        XCTAssertTrue(begin(leftEdge))
        slide(to: 0.3)
        drainMain()
        XCTAssertTrue(levels.writes.isEmpty)
        XCTAssertFalse(shown.isEmpty)
        XCTAssertTrue(shown.allSatisfy { $0.value == nil && $0.unavailable == .noAdjustableDisplay })
        context.continuousEnded(device: 1)
        assertReleased("lift")
        if case .systemLevels(let list) = engine.execute(.listSystemLevels, from: .ui) {
            XCTAssertEqual(list, [SystemLevelInfo(level: .brightness, unavailable: .noAdjustableDisplay),
                                  SystemLevelInfo(level: .volume, unavailable: nil)])
        } else {
            XCTFail("listSystemLevels")
        }
    }

    func testTheIndicatorFollows() {
        levels.set(.volume, 0.5)
        var shown: [LevelIndicator] = []
        engine.onLevelIndicator = { shown.append($0) }
        XCTAssertTrue(begin(rightEdge))
        slide(to: 0.2)
        drainMain()
        XCTAssertEqual(shown.last?.level, .volume)
        XCTAssertEqual(shown.last?.value ?? 0, 0.7, accuracy: 1e-9)
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    /// The pointer is held while the finger rests, so the indicator stays and says why.
    func testTheIndicatorIsShownAgainWhileTheFingerRests() {
        let clock = SliderClock()
        h.tearDown()
        h = makeHarness(timing: LevelSlider.Timing(watchdogInterval: 3600), now: { clock.now })
        engine.start()
        setRules([Rule(name: "Volume", trigger: rightEdge, actions: [.adjustLevel(level: .volume)])])
        var shown = 0
        engine.onLevelIndicator = { _ in shown += 1 }
        XCTAssertTrue(begin(rightEdge))
        slide(to: 0.1)
        drainMain()
        let moving = shown
        for _ in 0..<10 {
            clock.advance(0.1)
            slide(to: 0.1)
            drainMain()
        }
        XCTAssertEqual(shown - moving, 2)
        XCTAssertEqual(levels.writes.count, 1)
    }

    private func drainMain() {
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    // MARK: - Checked once, at the start

    func testNoRuleNoAppNoPauseNoStart() {
        engine.frontApp.bundleID.set("other.app")
        XCTAssertFalse(begin(rightEdge), "the volume rule works only in test.front")
        XCTAssertTrue(begin(leftEdge), "the brightness rule works everywhere")
        context.continuousEnded(device: 1)
        assertReleased("lift")

        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertFalse(begin(leftEdge))
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)

        // An app on the exclusion list.
        engine.frontApp.bundleID.set("test.front")
        setRules([Rule(name: "Off", enabled: false, trigger: leftEdge, actions: [.adjustLevel(level: .brightness)])])
        XCTAssertFalse(begin(leftEdge), "a rule that is off")
        setRules([Rule(name: "Odd", trigger: leftEdge, actions: [.adjustLevel(level: .brightness), .hideFrontApp])])
        XCTAssertFalse(begin(leftEdge), "a rule that mixes a level with a one-off action never runs")
        XCTAssertEqual(pointer.counts.holds, 1, "the pointer was held for the one slide that began, only")
        XCTAssertTrue(levels.writes.isEmpty)
    }

    func testTheFrontAppChangingMidSlideDoesNotStopIt() {
        levels.set(.volume, 0.5)
        XCTAssertTrue(begin(rightEdge))
        engine.frontApp.bundleID.set("other.app")
        slide(to: 0.1)
        XCTAssertEqual(levels.value(.volume), 0.6, accuracy: 1e-9, "checked once, at the start")
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    func testOneSlideAtATimeAndOnlyItsDeviceCounts() {
        levels.set(.brightness, 0.5)
        XCTAssertTrue(begin(leftEdge, device: 1))
        XCTAssertFalse(begin(leftEdge, device: 2), "a slide on another trackpad meanwhile")
        slide(to: 0.3, device: 2)
        XCTAssertEqual(levels.value(.brightness), 0.5, accuracy: 1e-9)
        context.continuousEnded(device: 2)
        settle()
        XCTAssertTrue(pointer.isHeld, "the other device's end ends nothing")
        context.continuousEnded(device: 1)
        assertReleased("lift")
    }

    func testRecordingATriggerRecordsTheSlideAndHoldsNothing() {
        var outcome: TriggerRecordingOutcome?
        engine.onTriggerRecordingFinished = { outcome = $0 }
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        XCTAssertTrue(begin(rightEdge), "recording takes the touch")
        drainMain()
        XCTAssertEqual(outcome, .recorded(rightEdge))
        XCTAssertEqual(pointer.counts.holds, 0)
        XCTAssertFalse(engine.slider.isSliding)
    }

    func testRunningAnEdgeRuleByNameOrItsActionDoesNothing() {
        let result = engine.execute(.runRule(name: "Brightness"), from: .ui)
        guard case .failed = result else { return XCTFail("\(result)") }
        // A level under a tap, beside another action: neither runs.
        setRules([Rule(name: "Mixed", trigger: .trackpadTap(fingers: 4), actions: [.adjustLevel(level: .volume), .hideFrontApp])])
        guard case .failed = engine.execute(.runRule(name: "Mixed"), from: .ui) else { return XCTFail("ran") }
        XCTAssertFalse(context.fire(.trackpadTap(fingers: 4)))
        let sentinel = Action.openApp(bundleID: "test.sentinel")
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [.adjustLevel(level: .volume), sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        XCTAssertEqual(h.handler.take(), [sentinel], "a level action is never a one-off")
        settle()
        XCTAssertEqual(pointer.counts.holds, 0)
        XCTAssertTrue(levels.writes.isEmpty)
    }

    // MARK: - Every way out releases the pointer

    /// Pausing just as a slide begins: it is refused, or ended by the pause, never left running.
    func testPauseWhileASlideBegins() {
        let context = self.context
        for round in 0..<200 {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInteractive).async {
                _ = context.beginContinuous(self.leftEdge, device: 1)
                done.signal()
            }
            if round % 2 == 0 { usleep(UInt32(round % 10)) }
            XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
            done.wait()
            XCTAssertFalse(engine.slider.isSliding)
            XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        }
        XCTAssertFalse(engine.slider.begin(level: .volume, device: 1, isPaused: { true }))
        assertReleased("pause")
    }

    /// No marker, no hold: after a crash nobody would know that the pointer must be released.
    func testThePointerIsNotHeldWithoutItsMarker() throws {
        let state = marker.deletingLastPathComponent()
        try FileManager.default.removeItem(at: state)
        XCTAssertTrue(begin(leftEdge))
        XCTAssertTrue(pointer.isHeld, "a missing folder is made")
        context.continuousEnded(device: 1)
        assertReleased("lift")
        try FileManager.default.removeItem(at: state)
        try Data().write(to: state)
        let before = pointer.counts.holds
        XCTAssertTrue(begin(leftEdge), "the level still follows")
        XCTAssertEqual(pointer.counts.holds, before)
        context.continuousEnded(device: 1)
        settle()
        XCTAssertFalse(engine.slider.isSliding)
    }

    func testPauseReleases() {
        XCTAssertTrue(begin(leftEdge))
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        assertReleased("pause")
        slide(to: 0.4)
        XCTAssertTrue(levels.writes.isEmpty, "frames after the end change nothing")
    }

    func testRulesChangedOrReloadedRelease() {
        XCTAssertTrue(begin(leftEdge))
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        assertReleased("reload")
        XCTAssertTrue(begin(leftEdge))
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])), from: .ui), .ok)
        assertReleased("a rule saved")
    }

    func testModuleStoppedReleases() {
        XCTAssertTrue(begin(leftEdge))
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
        assertReleased("trackpad module off")
    }

    func testSleepReleases() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            XCTAssertTrue(begin(leftEdge), name.rawValue)
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            assertReleased(name.rawValue)
        }
    }

    func testQuitReleasesBeforeStopReturns() {
        XCTAssertTrue(begin(leftEdge))
        engine.stop()
        XCTAssertFalse(pointer.isHeld, "released before stop returns, no settling")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    /// A finger may start a slide just as the app quits: the input thread still runs for a moment after the
    /// pointer was released for the last time.
    func testNoSlideBeginsOnceQuitHasReleasedThePointer() {
        let context = self.context
        engine.stop()
        XCTAssertFalse(context.beginContinuous(leftEdge, device: 1))
        settle()
        XCTAssertEqual(pointer.counts.holds, 0)
    }

    func testDeviceGoneThroughTheRealTouchSessions() {
        // The module's path: a gone device's session reports the end, the module passes it on.
        let sessions = TouchSessions(settings: GestureSettings())
        sessions.configure(activeTriggers: [leftEdge], settings: GestureSettings())
        sessions.setDevices([TouchDevice(id: 4, kind: .magicTrackpad)])
        var began = false
        for i in 0..<20 {
            let frame = TouchFrame(timestamp: Double(i) * 0.01, touches: [TouchPoint(id: 1, x: 0.02, y: 0.2 + Double(i) * 0.02)], device: 4)
            for event in sessions.processEvents(frame, shouldBegin: { self.context.beginContinuous($0, device: 4) }) {
                if case .began = event { began = true }
                if case .changed(_, let p) = event { context.continuousChanged(device: 4, progress: p) }
            }
        }
        settle()
        XCTAssertTrue(began)
        XCTAssertTrue(pointer.isHeld)
        for (device, event) in sessions.setDevices([]) {
            if case .ended = event { context.continuousEnded(device: device) }
        }
        assertReleased("device gone")
    }

    func testWatchdogEndsASlideWhoseFramesStoppedWithoutAnyFrame() {
        h.tearDown()
        h = makeHarness(timing: LevelSlider.Timing(frameTimeout: 0.15, maxDuration: 60, watchdogInterval: 0.05))
        engine.start()
        setRules([Rule(name: "Brightness", trigger: leftEdge, actions: [.adjustLevel(level: .brightness)])])
        XCTAssertTrue(begin(leftEdge))
        XCTAssertTrue(pointer.isHeld)
        // No frame, no lift, nothing from the module: only time passes.
        let deadline = Date().addingTimeInterval(5)
        while pointer.isHeld && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        assertReleased("watchdog: frames stopped")
    }

    func testWatchdogEndsASlideThatLastsTooLong() {
        h.tearDown()
        let clock = SliderClock()
        h = makeHarness(timing: LevelSlider.Timing(frameTimeout: 0.5, maxDuration: 60, watchdogInterval: 3600),
                        now: { clock.now })
        engine.start()
        setRules([Rule(name: "Brightness", trigger: leftEdge, actions: [.adjustLevel(level: .brightness)])])
        XCTAssertTrue(begin(leftEdge))
        for _ in 0..<119 {
            clock.advance(0.5)
            context.continuousChanged(device: 1, progress: 0)
            engine.slider.pointerQueue.sync { engine.slider.checkWatchdog() }
        }
        settle()
        XCTAssertTrue(pointer.isHeld, "59.5 s of frames: still sliding")
        clock.advance(0.6)
        context.continuousChanged(device: 1, progress: 0)
        engine.slider.pointerQueue.sync { engine.slider.checkWatchdog() }
        assertReleased("watchdog: too long")
    }

    // MARK: - After a crash

    func testAMarkerFromACrashReleasesThePointerAtTheNextStartAndOnlyThen() throws {
        let root = h.root
        h.tearDown()
        // No marker: the next start leaves the pointer alone (another app may hold it).
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        h = makeHarness(root: root)
        engine.start()
        settle()
        XCTAssertEqual(pointer.counts.releases, 0)
        engine.stop()
        // A crash mid-slide leaves the marker.
        try Data().write(to: h.store.pointerHoldMarkerURL)
        h = makeHarness(root: root)
        engine.start()
        settle()
        XCTAssertEqual(pointer.counts.releases, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.store.pointerHoldMarkerURL.path))
    }
}

/// A monotonic clock that moves only when a test moves it; read from any thread.
final class SliderClock {
    private let lock = NSLock()
    private var value: TimeInterval = 1000

    var now: TimeInterval { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ seconds: TimeInterval) { lock.lock(); value += seconds; lock.unlock() }
}
