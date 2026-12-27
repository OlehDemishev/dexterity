import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// A listen-only tap that is never made: the test hands the events over on the input thread, as the real one does.
final class FakeMacroPointerTap: MacroPointerTapping {
    var onEvent: ((CGEventType, CGEvent) -> Void)?
    var onMediaKey: ((Bool) -> Void)?
    var onDisabled: (() -> Void)?
    var canStart = true
    /// macOS takes the tap away as soon as it is made.
    var isDisabledAtOnce = false
    private(set) var isRunning = false
    private(set) var starts = 0

    func start(on runLoop: CFRunLoop) -> Bool {
        starts += 1
        isRunning = canStart
        if isDisabledAtOnce { onDisabled?() }
        return canStart
    }

    func stop() { isRunning = false }
}

/// Recording a macro in the engine (#114, ADR-0061 part 2). Fakes only: a key tap and a pointer tap that are never
/// installed, a made-up Mac and clock.
final class MacroRecordingEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let system = FakeMacroSystem()
    private let pointerTap = FakeMacroPointerTap()
    private let keyTap = KeyEventTap(installs: false)
    private let secure = Atomic(false)
    private let clock = Atomic<TimeInterval>(1000)
    private var signs: [MacroSignState] = []
    private var signShown: MacroSignShown? = MacroSignShown(windows: [77], frames: [CGRect(x: 500, y: 0, width: 200, height: 60)])
    private var results: [MacroRecordingFinished] = []
    private var shown: [String] = []
    private var number = 0
    private let front = "test.front"
    private var rules: [Rule] = []

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(rules: [Rule] = [], excluded: [String] = [], module: DexterityModule? = nil) throws {
        self.rules = rules
        let keyboard = KeyboardModule(tap: keyTap, permissionsGranted: { true }, keyPosting: FakeKeyPoster(),
                                      secureInputIsOn: { [secure] in secure.value })
        h = EngineHarness(keyboardModule: module ?? keyboard,
                          ruleApprovals: InMemoryRuleApprovalStore(approved: Set(rules.map(\.fingerprint))),
                          monotonicNow: { [clock] in clock.value }, secureInput: { [secure] in secure.value },
                          macroSystem: system, macroPointer: pointerTap)
        let data = try JSONEncoder().encode(RuleFile(profile: "default", rules: rules))
        try data.write(to: h.store.ruleFileURL("default"), options: .atomic)
        if !excluded.isEmpty {
            var settings = AppSettings()
            settings.excludedApps = excluded
            XCTAssertTrue(h.store.save(settings))
        }
        engine.onShowHUD = { [unowned self] in shown.append($0) }
        engine.onMacroSign = { [unowned self] state in
            signs.append(state)
            return signShown
        }
        engine.onMacroRecording = { [unowned self] in results.append($0) }
        engine.start()
        engine.frontApp.bundleID.set(front)
    }

    @discardableResult
    private func record(origin: MacroOrigin = .window, room: Int = 200) -> CommandResult {
        let result = engine.execute(.startMacroRecording(origin: origin, room: room), from: .ui)
        if case .macroRecordingStarted(let n) = result { number = n }
        return result
    }

    private func assertRefused(room: Int = 200, file: StaticString = #filePath, line: UInt = #line) {
        if case .macroRecordingStarted = record(room: room) { XCTFail("it started", file: file, line: line) }
        XCTAssertNil(engine.macroRecording.recordingNumber, file: file, line: line)
    }

    private func pump(_ seconds: TimeInterval = 0.02) {
        let done = expectation(description: "pump")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    private func wait(until what: String, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("never: \(what)") }
            pump(0.005)
        }
    }

    /// A key event through the real key tap code. True if the tap kept it back.
    @discardableResult
    private func key(_ name: String, type: CGEventType = .keyDown, flags: CGEventFlags = [], repeated: Bool = false,
                     marker: Int64 = 0) -> Bool {
        clock.set(clock.value + 0.1)
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(KeyCodes.code(for: name)!),
                            keyDown: type != .keyUp)!
        event.type = type
        event.flags = flags
        event.timestamp = 0
        if repeated { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        if marker != 0 { event.setIntegerValueField(.eventSourceUserData, value: marker) }
        return engine.inputThread.performSync { [keyTap] in keyTap.handle(type: type, event: event) == nil }
    }

    private func mouse(_ type: CGEventType, at point: CGPoint, state: Int = 1, button: Int? = nil, window: Int = 0,
                       flags: CGEventFlags = [], marker: Int64 = 0) {
        let kind: CGMouseButton = type == .rightMouseDown || type == .rightMouseUp ? .right : .left
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: kind)!
        event.timestamp = 0
        event.flags = flags
        event.setIntegerValueField(.mouseEventClickState, value: Int64(state))
        if let button { event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button)) }
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        engine.inputThread.performSync { [pointerTap] in pointerTap.onEvent?(type, event) }
    }

    private func click(_ point: CGPoint = CGPoint(x: 130, y: 240), state: Int = 1, window: Int = 0) {
        clock.set(clock.value + 0.1)
        mouse(.leftMouseDown, at: point, state: state, window: window)
        mouse(.leftMouseUp, at: point, state: state, window: window)
    }

    private func recorded(file: StaticString = #filePath, line: UInt = #line) -> MacroRecording {
        wait(until: "the result") { !results.isEmpty }
        XCTAssertEqual(results.map(\.number), [number], file: file, line: line)
        return results.last?.recording ?? MacroRecording()
    }

    private func step(_ name: String, _ modifiers: [KeyModifier] = []) -> MacroStep {
        .key(combo: KeyCombo(key: name, modifiers: modifiers), app: front)
    }

    private var isListening: Bool { engine.inputThread.performSync { [keyTap, pointerTap] in pointerTap.isRunning || (keyTap.recording != nil) } }

    // MARK: - What is taken down

    func testKeysAndClicksBecomeStepsAndGoOnUnchanged() throws {
        try start()
        XCTAssertEqual(record(), .macroRecordingStarted(number: 1))
        XCTAssertEqual(signs, [.open(number: 1)])
        XCTAssertFalse(key("c", flags: .maskCommand))
        XCTAssertFalse(key("c", type: .keyUp, flags: .maskCommand))
        clock.set(clock.value + 2)
        click()
        click(state: 2)
        XCTAssertEqual(engine.execute(.stopMacroRecording(number: number), from: .ui), .ok)
        let result = recorded()
        XCTAssertEqual(result.steps, [step("c", [.cmd]), .pause(seconds: 2.2),
                                      .click(MacroClick(x: 30, y: 40, count: 2, app: front))])
        XCTAssertEqual(result.end, .stopped)
        XCTAssertTrue(result.leftOut.isEmpty)
        XCTAssertEqual(signs, [.open(number: 1), .closed])
        XCTAssertFalse(isListening)
    }

    func testDexteritysOwnEventsItsWindowsAndTheSignAreNeverSteps() throws {
        try start()
        record(origin: .screen)
        key("a", marker: syntheticEventMarker)
        key("b", marker: typingGivenBackMarker)
        mouse(.leftMouseDown, at: CGPoint(x: 10, y: 100), marker: syntheticEventMarker)
        mouse(.leftMouseUp, at: CGPoint(x: 10, y: 100), marker: syntheticEventMarker)
        click(CGPoint(x: 600, y: 30))
        click(CGPoint(x: 10, y: 100), window: 77)
        engine.ownUI.set(OwnUISnapshot(windows: [88]))
        click(CGPoint(x: 10, y: 100), window: 88)
        engine.ownUI.set(OwnUISnapshot(menusOpen: 1))
        key("c")
        click(CGPoint(x: 10, y: 100))
        engine.inputThread.performSync { [pointerTap] in pointerTap.onMediaKey?(false) }
        engine.ownUI.set(OwnUISnapshot())
        engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        key("d")
        click(CGPoint(x: 10, y: 100))
        engine.frontApp.bundleID.set(nil)
        key("e")
        engine.frontApp.bundleID.set(front)
        key("f")
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        let result = recorded()
        XCTAssertEqual(result.steps, [step("f")])
        XCTAssertTrue(result.leftOut.isEmpty)
    }

    func testWhatIsLeftOutIsCounted() throws {
        try start(excluded: ["test.excluded"])
        record(origin: .screen)
        key("a", flags: .maskSecondaryFn)
        key("left", flags: .maskSecondaryFn)
        key("left", repeated: true)
        mouse(.leftMouseDown, at: .zero)
        mouse(.leftMouseDragged, at: CGPoint(x: 40, y: 0))
        mouse(.leftMouseUp, at: CGPoint(x: 40, y: 0))
        mouse(.leftMouseDown, at: .zero, flags: .maskShift)
        mouse(.otherMouseDown, at: .zero, button: 4)
        engine.inputThread.performSync { [pointerTap] in pointerTap.onMediaKey?(false) }
        engine.frontApp.bundleID.set("test.excluded")
        key("b")
        engine.inputThread.performSync { [pointerTap] in pointerTap.onMediaKey?(false) }
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        let result = recorded()
        XCTAssertEqual(result.steps, [step("left")])
        var expected = MacroLeftOut()
        (expected.specialKeys, expected.repeats, expected.drags) = (2, 1, 1)
        (expected.modifiedClicks, expected.otherButtons, expected.excluded) = (1, 1, 2)
        XCTAssertEqual(result.leftOut, expected)
    }

    func testAWindowThatDoesNotAnswerLeavesTheClickOutAndNoWindowIsAskedForOtherOrigins() throws {
        try start()
        system.set { $0.window = nil }
        record()
        click()
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        XCTAssertEqual(recorded().steps, [])
        XCTAssertEqual(recorded().leftOut.unplaced, 1)
        results = []
        let asked = Atomic(0)
        system.set { $0.onWindow = { asked.set(asked.value + 1) } }
        for origin in [MacroOrigin.screen, .pointer] {
            results = []
            record(origin: origin)
            click()
            engine.execute(.stopMacroRecording(number: number), from: .ui)
            XCTAssertEqual(recorded().steps.count, 1)
        }
        XCTAssertEqual(asked.value, 0)
    }

    func testASlowWindowDoesNotHoldUpTheInputThreadAndTheOrderStays() throws {
        try start()
        let release = DispatchSemaphore(value: 0)
        system.set { $0.onWindow = { _ = release.wait(timeout: .now() + 10) } }
        record()
        click()
        key("a")
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        XCTAssertFalse(isListening, "the taps go at once")
        XCTAssertTrue(results.isEmpty)
        release.signal()
        XCTAssertEqual(recorded().steps, [.click(MacroClick(x: 30, y: 40, app: front)), step("a")])
    }

    // MARK: - While it records

    func testNoRuleRunsMeanwhileAndTheUsersPauseIsNotTouched() throws {
        let shortcut = Rule(name: "Hide", trigger: .keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.ctrl])),
                            actions: [.hideFrontApp])
        let leader = Rule(name: "Leader", trigger: .sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]),
                          actions: [.quitFrontApp])
        try start(rules: [shortcut, leader])
        record()
        XCTAssertFalse(key("m", flags: .maskControl))
        XCTAssertFalse(key("f13"))
        XCTAssertFalse(key("l"))
        XCTAssertNotEqual(engine.execute(.runRule(name: "Hide"), from: .ui), .ok)
        XCTAssertNotEqual(engine.execute(.runRule(name: "Hide"), from: .cli), .ok)
        XCTAssertNotEqual(engine.execute(.runActions(actions: [.hideFrontApp]), from: .ui), .ok)
        engine.runActions([.playMacro(macro: Macro(steps: [step("z")]))])
        pump()
        h.drainActions()
        XCTAssertFalse(engine.status.paused)
        XCTAssertEqual(h.handler.performed.filter { $0 != .hideFrontApp && $0 != .quitFrontApp }, h.handler.performed)
        XCTAssertEqual(system.posted, [])
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        XCTAssertEqual(recorded().steps.filter { !$0.isPause }.count, 3, "they are steps")
        XCTAssertTrue(key("m", flags: .maskControl), "the rules run again")
    }

    // MARK: - Every end

    /// Records a key, does `end`, and checks what every end leaves behind.
    private func assertEnds(_ reason: MacroRecordingEnd?, file: StaticString = #filePath, line: UInt = #line,
                            _ end: () -> Void) {
        results = []
        signs = []
        secure.set(false)
        XCTAssertEqual(record(), .macroRecordingStarted(number: number), file: file, line: line)
        key("a")
        end()
        end()
        wait(until: "it ends") { signs.last == .closed && !isListening }
        pump()
        if let reason, reason != .dismissed, reason != .quit {
            wait(until: "the result") { !results.isEmpty }
            XCTAssertEqual(results.count, 1, "once", file: file, line: line)
            XCTAssertEqual(results.first?.recording.end, reason, file: file, line: line)
            XCTAssertEqual(results.first?.recording.steps, [step("a")], file: file, line: line)
        } else {
            XCTAssertEqual(results, [], "nothing is delivered", file: file, line: line)
        }
        XCTAssertEqual(signs.filter { $0 == .closed }.count, 1, file: file, line: line)
        XCTAssertNil(engine.macroRecording.recordingNumber, file: file, line: line)
        XCTAssertNil(Mirror(reflecting: engine.macroRecording).descendant("machine", "some"), "nothing is kept",
                     file: file, line: line)
    }

    func testStopAndTheTimeAndTheStepsEndIt() throws {
        try start()
        assertEnds(.stopped) { engine.execute(.stopMacroRecording(number: number), from: .ui) }
        assertEnds(.time) { clock.set(clock.value + 60) }
        assertEnds(.dismissed) { engine.execute(.cancelMacroRecording(number: number), from: .ui) }
        results = []
        record(room: 2)
        key("a")
        key("a")
        XCTAssertEqual(recorded().end, .full)
        XCTAssertEqual(recorded().steps.count, 2)
        XCTAssertFalse(isListening)
    }

    func testAPasswordFieldEndsItAndKeepsOnlyWhatCameBefore() throws {
        try start()
        assertEnds(.secureInput) { secure.set(true) }
        assertEnds(.secureInput) {
            secure.set(true)
            key("p")
            click()
        }
        secure.set(true)
        XCTAssertNotEqual(record(), .macroRecordingStarted(number: number))
    }

    func testPauseSleepModuleReloadAndSavesEndIt() throws {
        try start()
        assertEnds(.paused) { engine.execute(.setPaused(paused: true), from: .ui) }
        engine.execute(.setPaused(paused: false), from: .ui)
        assertEnds(.asleep) {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        pump()
        assertEnds(.changed) { engine.execute(.reloadConfig, from: .ui) }
        assertEnds(.changed) { engine.execute(.updateGestureSettings(settings: GestureSettings()), from: .ui) }
        assertEnds(.changed) { engine.execute(.saveQuitProtection(settings: QuitProtectionSettings()), from: .ui) }
        assertEnds(.changed) { engine.execute(.saveKeepAwake(settings: KeepAwakeSettings()), from: .ui) }
        assertEnds(.otherRecording) { engine.execute(.startTriggerRecording, from: .ui) }
        engine.execute(.cancelTriggerRecording, from: .ui)
        assertEnds(.otherRecording) { engine.execute(.startShapeRecording, from: .ui) }
        engine.execute(.cancelShapeRecording, from: .ui)
        engine.execute(.setTouchVisualizer(active: true), from: .ui)
        assertEnds(.gestureCheck) {
            engine.execute(.setGestureCheck(arm: [.trackpadHold(fingers: 3)], holdRules: true), from: .ui)
        }
        engine.execute(.setGestureCheck(arm: [], holdRules: false), from: .ui)
        engine.onCleaningScreen = { _ in true }
        assertEnds(.cleaning) { engine.execute(.startCleaningLock, from: .ui) }
        engine.execute(.endCleaningLock, from: .ui)
        assertEnds(.keyboardStopped) { engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui) }
    }

    func testADisabledTapAndALostPermissionEndIt() throws {
        try start()
        assertEnds(.tapFailed) {
            let event = CGEvent(source: nil)!
            engine.inputThread.performSync { [keyTap] in _ = keyTap.handle(type: .tapDisabledByTimeout, event: event) }
        }
        assertEnds(.tapFailed) { engine.inputThread.performSync { [pointerTap] in pointerTap.onDisabled?() } }
        assertEnds(.noPermission) { h.permissions.trusted = false }
        h.permissions.trusted = true
    }

    func testQuitForgetsIt() throws {
        try start()
        assertEnds(.quit) { engine.stop() }
    }

    /// The limit holds while main does nothing: the input thread and the recording's own timer look at it.
    func testTheTimeLimitHoldsWhileMainHangs() throws {
        try start()
        record()
        key("a")
        clock.set(clock.value + 61)
        XCTAssertFalse(key("b"))
        XCTAssertFalse(engine.inputThread.performSync { [pointerTap] in pointerTap.isRunning }, "main was not run")
        XCTAssertNil(engine.macroRecording.recordingNumber)
        XCTAssertEqual(recorded().steps, [step("a")])

        results = []
        record()
        clock.set(clock.value + 61)
        let deadline = Date(timeIntervalSinceNow: 10)
        while engine.inputThread.performSync({ [pointerTap] in pointerTap.isRunning }), Date() < deadline { usleep(2000) }
        XCTAssertFalse(engine.inputThread.performSync { [pointerTap] in pointerTap.isRunning }, "the timer alone ends it")
        XCTAssertEqual(recorded().end, .time)
    }

    // MARK: - Refusals and late results

    func testItDoesNotStartWithoutASignATapOrARunningKeyboard() throws {
        try start()
        signShown = nil
        assertRefused()
        XCTAssertFalse(isListening)
        signShown = MacroSignShown()
        pointerTap.canStart = false
        assertRefused()
        pointerTap.canStart = true
        pointerTap.isDisabledAtOnce = true
        assertRefused()
        XCTAssertFalse(isListening)
        pointerTap.isDisabledAtOnce = false
        assertRefused(room: 0)
        engine.execute(.setPaused(paused: true), from: .ui)
        assertRefused()
        engine.execute(.setPaused(paused: false), from: .ui)
        engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui)
        assertRefused()
        XCTAssertFalse(isListening)
        pump()
        XCTAssertEqual(results, [])
    }

    func testAnOlderRecordingsStopAndResultAreDropped() throws {
        try start()
        record()
        key("a")
        let first = number
        record()
        XCTAssertEqual(number, first + 1)
        XCTAssertEqual(engine.execute(.stopMacroRecording(number: first), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.cancelMacroRecording(number: first), from: .ui), .ok)
        XCTAssertEqual(engine.macroRecording.recordingNumber, number)
        key("b")
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        XCTAssertEqual(recorded().steps, [step("b")])
    }

    /// The end of a recording is told from any thread, so it can come after the next one began: it must not take that one's tap.
    func testALateEndOfAnOlderRecordingLeavesTheNewTapAlone() throws {
        try start()
        record()
        let first = number
        record()
        engine.macroRecording.onEnded(first, .time)
        pump()
        engine.inputThread.performSync {}
        XCTAssertTrue(pointerTap.isRunning)
        XCTAssertEqual(engine.macroRecording.recordingNumber, number)
        click()
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        XCTAssertEqual(recorded().steps.count, 1)
        XCTAssertFalse(pointerTap.isRunning)
    }

    func testAResultNotYetHandedOverIsForgottenByCancel() throws {
        try start()
        let release = DispatchSemaphore(value: 0)
        system.set { $0.onWindow = { _ = release.wait(timeout: .now() + 10) } }
        record()
        click()
        engine.execute(.stopMacroRecording(number: number), from: .ui)
        engine.execute(.cancelMacroRecording(number: number), from: .ui)
        release.signal()
        pump(0.05)
        XCTAssertEqual(results, [])
        XCTAssertNil(Mirror(reflecting: engine.macroRecording).descendant("machine", "some"))
    }

    /// The steps are already on their way to main when the cancel, or Quit, comes.
    func testAResultOnItsWayIsDroppedByCancelAndQuit() throws {
        for quits in [false, true] {
            try start()
            record()
            key("a")
            engine.execute(.stopMacroRecording(number: number), from: .ui)
            // Main is busy here, so the hand-over can only be queued behind this.
            Thread.sleep(forTimeInterval: 0.05)
            if quits { engine.stop() } else { engine.execute(.cancelMacroRecording(number: number), from: .ui) }
            pump(0.05)
            XCTAssertEqual(results, [], "quits: \(quits)")
            h.tearDown()
            h = nil
        }
    }

    /// The questions of a cancelled recording are not put to a slow app: the next recording's would wait for them.
    func testACancelledRecordingAsksNoMoreWindows() throws {
        try start()
        let release = DispatchSemaphore(value: 0), asked = Atomic(0)
        system.set { $0.onWindow = {
            asked.set(asked.value + 1)
            _ = release.wait(timeout: .now() + 10)
        } }
        record()
        for _ in 0..<3 { click() }
        wait(until: "the first question") { asked.value == 1 }
        engine.execute(.cancelMacroRecording(number: number), from: .ui)
        for _ in 0..<3 { release.signal() }
        pump(0.05)
        XCTAssertEqual(asked.value, 1)
    }

    func testTheProgressOfTheSignAndNothingInTheStatus() throws {
        try start()
        XCTAssertEqual(engine.execute(.getMacroRecording, from: .ui), .macroRecording(nil))
        record()
        key("j", flags: .maskCommand)
        clock.set(clock.value + 3)
        guard case .macroRecording(let progress?) = engine.execute(.getMacroRecording, from: .ui) else { return XCTFail() }
        XCTAssertEqual(progress.steps, 1)
        XCTAssertEqual(progress.seconds, 3.1, accuracy: 0.01)
        let status = "\(engine.status)"
        XCTAssertFalse(status.contains(front))
        XCTAssertFalse(status.contains("cmd"))
        XCTAssertEqual(engine.status.lastEvent, "—")
    }

    func testTheFilesDoNotLog() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Macro/MacroRecorder.swift", "Sources/DexterityEngine/Input/MacroRecording.swift"] {
            let text = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "print(", "NSLog", "Logger(", "os_log"] { XCTAssertFalse(text.contains(word), "\(file): \(word)") }
        }
    }

    // MARK: - Random

    /// Events and ends at random moments, on the engine with its real tap code. Always: nothing is taken down after an
    /// end, the result is storable, and no tap is left. `MODEL_SEED=n swift test --filter MacroRecordingEngineTests`
    /// replays one run.
    func testRandomRecordingsWithRandomEnds() throws {
        let chosen = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap(UInt64.init)
        try start()
        engine.onCleaningScreen = { _ in true }
        for seed in chosen.map({ [$0] }) ?? (1...60).map({ $0 }) {
            var random = SeededEngineRandom(state: seed)
            results = []
            signs = []
            secure.set(false)
            record(origin: MacroOrigin.allCases.randomElement(using: &random)!,
                   room: Bool.random(using: &random) ? Int.random(in: 1...6, using: &random) : 200)
            XCTAssertNotNil(engine.macroRecording.recordingNumber, "seed \(seed)")
            let names = ["a", "b", "c", "d"]
            let endsAt = Int.random(in: 0...30, using: &random)
            for i in 0..<30 {
                if i == endsAt {
                    switch Int.random(in: 0...5, using: &random) {
                    case 0: engine.execute(.stopMacroRecording(number: number), from: .ui)
                    case 1: engine.execute(.setPaused(paused: true), from: .ui)
                    case 2: secure.set(true)
                    case 3: clock.set(clock.value + 100)
                    case 4: engine.execute(.reloadConfig, from: .ui)
                    default: engine.inputThread.performSync { [pointerTap] in pointerTap.onDisabled?() }
                    }
                }
                // After the end these are marked with "z", which nothing may hold.
                let after = i >= endsAt
                switch Int.random(in: 0...4, using: &random) {
                case 0, 1: key(after ? "z" : names.randomElement(using: &random)!, repeated: Int.random(in: 0...5, using: &random) == 0)
                case 2: click(state: Int.random(in: 1...4, using: &random))
                case 3: mouse(.leftMouseDown, at: CGPoint(x: 130, y: 240))
                default: mouse(.leftMouseUp, at: CGPoint(x: Int.random(in: 0...1, using: &random) == 0 ? 130 : 300, y: 240))
                }
            }
            if engine.macroRecording.recordingNumber != nil {
                engine.execute(.stopMacroRecording(number: number), from: .ui)
            }
            wait(until: "the result of seed \(seed)") { !results.isEmpty && !isListening }
            guard let steps = results.first?.recording.steps else { return }
            XCTAssertTrue(steps.isEmpty || Macro(steps: steps).isStorable, "seed \(seed)")
            if endsAt < 30 {
                XCTAssertFalse(steps.contains { if case .key(let combo, _) = $0 { return combo.key == "z" } else { return false } },
                               "seed \(seed): taken down after the end")
            }
            XCTAssertEqual(signs.last, .closed, "seed \(seed)")
            engine.execute(.setPaused(paused: false), from: .ui)
            pump(0.001)
        }
    }
}

private struct SeededEngineRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
