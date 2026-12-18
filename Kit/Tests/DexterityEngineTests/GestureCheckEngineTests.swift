import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The engine's side of the gesture check (#79, ADR-0045), with a fake trackpad module in a temp folder: a step
/// arms gestures in the visualizer's check only, holds the rules back without touching the user's Pause, and
/// every way a run can end gives the rules back exactly as the user left them. Results and step recordings go
/// into one folder per run beside the touch recordings.
final class GestureCheckEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private var context: ModuleContext { h.trackpad.context! }
    private let tap4 = Trigger.trackpadTap(fingers: 4)
    private let hold3 = Trigger.trackpadHold(fingers: 3)
    private let run = "2026-12-18-143205"

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        engine.start()
        engine.frontApp.bundleID.set("test.front")
        // The rule the owner really has: a 4-finger tap closes the app in front.
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "Hide", trigger: tap4, actions: [.hideFrontApp])), from: .ui), .ok)
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var runs: Bool { context.fireExplained(tap4) == Fired(accepted: true, outcome: .ran(rule: "Hide")) }
    private var heldBack: Bool { context.fireExplained(tap4) == Fired(accepted: false, outcome: .paused) }

    private func open() { XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: .ui), .ok) }

    @discardableResult
    private func step(_ arm: [Trigger], hold: Bool = true) -> CommandResult {
        engine.execute(.setGestureCheck(arm: arm, holdRules: hold), from: .ui)
    }

    private func results(_ steps: [GestureCheckResults.Step] = []) -> GestureCheckResults {
        GestureCheckResults(run: run, started: Date(timeIntervalSince1970: 1_797_604_325),
                            saved: Date(timeIntervalSince1970: 1_797_604_400), ending: .finished,
                            app: .init(version: "1.0", build: "7", macOS: "27.3"), steps: steps)
    }

    // MARK: - Holding the rules back

    func testAStepHoldsEveryRuleBackWithoutTheUsersPause() {
        open()
        XCTAssertTrue(runs)
        XCTAssertEqual(step([hold3]), .ok)
        XCTAssertTrue(heldBack, "the 4-finger tap rule does not run during an automatic step")
        XCTAssertFalse(context.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2)))
        XCTAssertFalse(engine.status.paused, "the menu still shows the user's own Pause: off")
        XCTAssertEqual(step([], hold: false), .ok)
        XCTAssertTrue(runs)
        XCTAssertFalse(engine.status.paused)
    }

    /// The menu must be able to say why no rule runs while the user's own Pause is off: a window left open
    /// behind others would otherwise look like a dead app.
    func testTheStatusSaysWhenTheCheckHoldsTheRulesBack() {
        XCTAssertNotEqual(engine.status.rulesHeldByGestureCheck, true)
        open()
        step([hold3])
        XCTAssertEqual(engine.status.rulesHeldByGestureCheck, true)
        step([hold3], hold: false)
        XCTAssertEqual(engine.status.rulesHeldByGestureCheck, false, "a step tried by hand: rules run")
        step([hold3])
        engine.execute(.setTouchVisualizer(active: false), from: .ui)
        XCTAssertEqual(engine.status.rulesHeldByGestureCheck, false, "the window closed")
    }

    func testHoldingBackEndsASlideAndDropsAWaitingTapAsPauseDoes() {
        open()
        let drops = h.trackpad.dropWaitingTapsCount
        step([hold3])
        XCTAssertEqual(h.trackpad.dropWaitingTapsCount, drops + 1)
        XCTAssertEqual(h.trackpad.mayWaitAtDrop.last, false, "no tap can begin to wait just after the drop")
        step([.trackpadHold(fingers: 4)])
        XCTAssertEqual(h.trackpad.dropWaitingTapsCount, drops + 1, "already held: nothing more to drop")
    }

    /// A manual step runs with the user's real rules.
    func testAManualStepLetsTheRulesRun() {
        open()
        step([hold3])
        XCTAssertTrue(heldBack)
        step([], hold: true)
        XCTAssertTrue(heldBack)
        XCTAssertEqual(step([.trackpadClick(fingers: 3)], hold: false), .ok)
        XCTAssertTrue(runs, "armed in the check, rules run")
        XCTAssertEqual(h.trackpad.checkTriggers, [.trackpadClick(fingers: 3)])
    }

    func testAUserWhoPausedStaysPaused() {
        engine.execute(.setPaused(paused: true), from: .ui)
        open()
        step([hold3])
        XCTAssertTrue(engine.status.paused)
        step([], hold: false)
        XCTAssertTrue(heldBack, "he had paused: the check leaves it so")
        XCTAssertTrue(engine.status.paused)
        engine.execute(.setPaused(paused: false), from: .ui)
        XCTAssertTrue(runs)
    }

    /// The user changes Pause during a run: his choice is what stays.
    func testTheUsersChoiceDuringARunIsWhatStays() {
        open()
        step([hold3])
        engine.execute(.setPaused(paused: true), from: .ui)
        XCTAssertTrue(engine.status.paused)
        step([], hold: false)
        XCTAssertTrue(heldBack, "paused during the run: stays paused")

        step([hold3])
        engine.execute(.setPaused(paused: false), from: .ui)
        XCTAssertTrue(heldBack, "un-paused during a step: the step still holds the rules back")
        XCTAssertFalse(engine.status.paused)
        step([], hold: false)
        XCTAssertTrue(runs, "and un-paused it stays after the run")
    }

    func testClosingTheWindowEndsTheCheck() {
        open()
        step([hold3])
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: false), from: .ui), .ok)
        XCTAssertTrue(runs)
        XCTAssertEqual(h.trackpad.checkTriggers, [])
        XCTAssertEqual(step([hold3]), .failed(message: "The Touch Visualizer is not open"))
        XCTAssertTrue(runs, "no step without the window")
    }

    func testQuitEndsTheCheck() {
        open()
        step([hold3])
        engine.stop()
        XCTAssertEqual(h.trackpad.checkTriggers, [])
        XCTAssertFalse(engine.status.paused)
    }

    func testOnlyTheVisualizerWindowMaySendIt() {
        open()
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertNotEqual(engine.execute(.setGestureCheck(arm: [hold3], holdRules: true), from: transport, confirmed: true), .ok)
            XCTAssertNotEqual(engine.execute(.saveGestureCheck(run: run, results: results()), from: transport, confirmed: true), .ok)
        }
        XCTAssertTrue(runs)
        XCTAssertTrue(h.trackpad.checkTriggerCalls.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.store.checksDirectory.path))
    }

    func testWithoutATouchModuleItFails() {
        let harness = EngineHarness(withTouchModule: false)
        defer { harness.tearDown() }
        harness.engine.start()
        XCTAssertEqual(harness.engine.execute(.setGestureCheck(arm: [hold3], holdRules: true), from: .ui),
                       .failed(message: "No touch module"))
    }

    // MARK: - Arming

    /// Only the module's check hears of the step's gestures; a key combo is no gesture.
    func testTheStepsGesturesGoToTheModulesCheckOnly() {
        open()
        let before = h.trackpad.restartCount
        let rules = engine.ruleFile.rules
        step([hold3, .trackpadTipTap(resting: 2, side: .left), .keyboardShortcut(combo: KeyCombo(key: "c", modifiers: [.ctrl, .opt]))])
        XCTAssertEqual(h.trackpad.checkTriggers, [hold3, .trackpadTipTap(resting: 2, side: .left)])
        step([hold3, .trackpadTipTap(resting: 2, side: .left)])
        XCTAssertEqual(h.trackpad.checkTriggerCalls.count, 1, "the same set is not sent again")
        XCTAssertEqual(context.fireExplained(hold3), Fired(accepted: false, outcome: .paused))
        step([], hold: false)
        XCTAssertEqual(context.fireExplained(hold3), Fired(accepted: false, outcome: .noRule), "armed in the check, no rule made")
        XCTAssertEqual(engine.ruleFile.rules, rules, "no rule made or changed")
        XCTAssertEqual(h.trackpad.restartCount, before)
    }

    // MARK: - Recordings into a run's folder

    func testAStepsRecordingIsSavedInTheRunsFolderUnderItsId() throws {
        let frames = [TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)])]
        XCTAssertEqual(engine.execute(.startTouchRecording(label: "swipe3-up-right", checkRun: run), from: .ui), .ok)
        h.trackpad.recordingToReturn = TouchRecording(expected: nil, note: "swipe3-up-right", frames: frames)
        guard case .recordingSaved(let path) = engine.execute(.stopTouchRecording, from: .ui) else { return XCTFail("not saved") }
        let folder = h.store.checksDirectory.appendingPathComponent(run)
        XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL,
                       folder.appendingPathComponent("swipe3-up-right.dexterity-touches.jsonl").standardizedFileURL)

        engine.execute(.startTouchRecording(label: "swipe3-up-right", checkRun: run), from: .ui)
        guard case .recordingSaved(let again) = engine.execute(.stopTouchRecording, from: .ui) else { return XCTFail("not saved") }
        XCTAssertTrue(again.hasSuffix("/swipe3-up-right-2.dexterity-touches.jsonl"), again)

        // An ordinary recording afterwards goes where it always did.
        engine.execute(.startTouchRecording(label: "plain"), from: .ui)
        guard case .recordingSaved(let plain) = engine.execute(.stopTouchRecording, from: .ui) else { return XCTFail("not saved") }
        XCTAssertEqual(URL(fileURLWithPath: plain).deletingLastPathComponent().standardizedFileURL,
                       h.store.recordingsDirectory.standardizedFileURL)
        XCTAssertEqual(h.store.latestRecording()?.lastPathComponent, URL(fileURLWithPath: plain).lastPathComponent,
                       "Report a Problem looks at the recordings folder only")
    }

    func testAnEmptyStepLeavesNoFile() {
        engine.execute(.startTouchRecording(label: "hold5", checkRun: run), from: .ui)
        h.trackpad.recordingToReturn = TouchRecording(expected: nil, note: "hold5", frames: [])
        XCTAssertEqual(engine.execute(.stopTouchRecording, from: .ui), .ok)
        let folder = h.store.checksDirectory.appendingPathComponent(run).appendingPathComponent("hold5.dexterity-touches.jsonl")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testARunNameNeverLeavesTheChecksFolder() {
        for bad in ["../../x", "2026-12-18", "2026-12-18-14320a", "2026-12-18-143205/..", "/tmp/x", "２026-12-18-143205", ""] {
            XCTAssertEqual(engine.execute(.startTouchRecording(label: "x", checkRun: bad), from: .ui),
                           .failed(message: "Not a gesture check run"), bad)
            XCTAssertEqual(engine.execute(.saveGestureCheck(run: bad, results: results()), from: .ui),
                           .failed(message: "Not a gesture check run"), bad)
        }
        XCTAssertNil(h.trackpad.recordingLabel, "no recording was started")
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.store.checksDirectory.path))
    }

    // MARK: - Results

    func testResultsAreWrittenWithTheMacsSettings() throws {
        h.trackpad.devices = [TouchDevice(id: 4, kind: .magicTrackpad, width: 156, height: 110.4)]
        h.systemPreferences.domains[SystemGestureMap.builtInDomain] = ["Clicking": .number(1)]
        var sent = results()
        sent.run = "2000-01-01-000000"
        guard case .gestureCheckSaved(let path) = engine.execute(.saveGestureCheck(run: run, results: sent), from: .ui) else {
            return XCTFail("not saved")
        }
        let folder = URL(fileURLWithPath: path)
        XCTAssertEqual(folder.standardizedFileURL, h.store.checksDirectory.appendingPathComponent(run).standardizedFileURL)
        let saved = try GestureCheckResults.decode(Data(contentsOf: folder.appendingPathComponent("results.json")))
        XCTAssertEqual(saved.run, run, "the folder's name, whatever the window wrote")
        XCTAssertEqual(saved.environment?.devices.map(\.kind), ["magicTrackpad"])
        XCTAssertEqual(saved.environment?.devices.first?.widthMM, 156)
        XCTAssertEqual(saved.environment?.trackpadSettings["builtIn.Clicking"], "1")
        XCTAssertEqual(saved.environment?.clicksWithoutTheButton, ["tapToClick"])
        let text = try String(contentsOf: folder.appendingPathComponent("results.txt"), encoding: .utf8)
        XCTAssertEqual(text, saved.text)

        // Saved again as the run goes on: replaced, not added to.
        XCTAssertEqual(engine.execute(.saveGestureCheck(run: run, results: results()), from: .ui),
                       .gestureCheckSaved(folder: path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: path).sorted(), ["results.json", "results.txt"])
    }

    func testResultsTooLargeAreNotWritten() {
        // A note is capped by the run; a file written by something else is not.
        var big = GestureCheckResults.make(GestureCheckRun(), run: run, started: Date(), saved: Date(), ending: .stopped, app: nil)
        big.steps[0].note = String(repeating: "x", count: GestureCheckResults.maxBytes)
        XCTAssertEqual(engine.execute(.saveGestureCheck(run: run, results: big), from: .ui),
                       .failed(message: "The results are too large to save"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.store.checksDirectory.appendingPathComponent(run).path))
    }
}

/// The real trackpad module with a fake device, fake buttons and a fake mouse tap (#79): what a step of the
/// gesture check arms reaches the visualizer's check only. The same frames fire the same triggers with and
/// without it, with rules and without; the buttons, the mouse tap and the pressure tap stay as the rules set them.
final class GestureCheckModuleTests: XCTestCase {
    private var backend: FakeMultitouchBackend!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var buttons: FakeMouseButtons!
    private var mouseTap: FakeMouseTap!
    private var pressureTap: FakePressureTap!
    private var input: InputThread!
    private var folder: URL!
    private let fired = Atomic<[Trigger]>([])

    /// Every gesture a step of the standard plan arms, and more.
    private let everything: Set<Trigger> = Set(GestureCheckPlan.standard.flatMap(\.arm))
        .union([.trackpadClick(fingers: 3), .trackpadForceClick(fingers: 1), .trackpadDoubleTap(fingers: 1)])

    override func setUp() {
        backend = FakeMultitouchBackend()
        router = FrameRouter()
        backend.router = router
        buttons = FakeMouseButtons()
        mouseTap = FakeMouseTap()
        pressureTap = FakePressureTap()
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: FakeScheduler()),
                                buttons: buttons, mouseTap: mouseTap, pressureTap: pressureTap)
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fired = self.fired
        let context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in fired.set(fired.value + [trigger]); return true },
            explained: ModuleContext.ExplainedHandler(
                fire: { trigger in
                    fired.set(fired.value + [trigger])
                    return Fired(accepted: true, outcome: .ran(rule: "R"))
                },
                begin: { _, _ in Fired(accepted: false, outcome: .noRule) }
            ),
            mayWaitForDoubleTap: { _ in false },
            statusChanged: {}
        )
        backend.present = [.init(key: 10)]
        rules([])
        XCTAssertTrue(module.start(context: context))
        settle()
    }

    override func tearDown() {
        module.stop()
        input.performSync {}
        input.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle() { input.performSync {} }

    private func rules(_ triggers: [Trigger]) {
        module.rulesDidChange(RuleIndex(rules: triggers.map { Rule(name: "r", trigger: $0, actions: [.hideFrontApp]) },
                                        excludedApps: []), settings: AppSettings())
        settle()
    }

    private func send(_ touches: [TouchPoint], at time: Double) {
        guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route") }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
    }

    private func fingers(_ count: Int, x: Double = 0.4, y: Double = 0.5) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0 + 1, x: x + Double($0) * 0.06, y: y, size: 0.8, phase: .touching) }
    }

    /// Taps with 1 to 5 fingers, a 3-finger swipe up, a 4-finger swipe to the right, two fingers turning.
    private func play(from start: Double) {
        var t = start
        func frame(_ touches: [TouchPoint]) {
            send(touches, at: t)
            t += 0.02
        }
        for n in 1...5 {
            frame(fingers(n)); frame(fingers(n)); frame([])
            t += 1
        }
        for i in 0..<10 { frame(fingers(3, y: 0.3 + Double(i) * 0.04)) }
        frame([])
        t += 1
        for i in 0..<10 { frame(fingers(4, x: 0.2 + Double(i) * 0.04)) }
        frame([])
        t += 1
        for i in 0..<12 {
            let angle = Double(i) * 0.08
            frame([TouchPoint(id: 1, x: 0.5 + 0.1 * cos(angle), y: 0.5 + 0.1 * sin(angle), size: 0.8, phase: .touching),
                   TouchPoint(id: 2, x: 0.5 - 0.1 * cos(angle), y: 0.5 - 0.1 * sin(angle), size: 0.8, phase: .touching)])
        }
        frame([])
        settle()
    }

    private func check(_ triggers: Set<Trigger>) {
        module.setCheckTriggers(triggers)
        settle()
    }

    private var tapsRunning: (mouse: Bool, pressure: Bool) { (mouseTap.isRunning, pressureTap.isRunning) }

    func testWithNoRulesNothingFiresWhateverTheCheckArms() {
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        check(everything)
        play(from: 0)
        XCTAssertEqual(fired.value, [], "no rule: nothing fires, armed in the check or not")
        XCTAssertFalse(tapsRunning.mouse, "a click step does not put the mouse tap in")
        XCTAssertFalse(tapsRunning.pressure)
        // What the check itself saw, by session: each gesture, with its zone where it has one.
        let checked = Set(feed.updates.value.compactMap { $0.latest?.checked }.compactMap(GestureKind.init))
        XCTAssertEqual(checked, [.tap(fingers: 1), .tap(fingers: 2), .tap(fingers: 3), .tap(fingers: 4), .tap(fingers: 5),
                                 .swipe(fingers: 3), .swipe(fingers: 4), .rotate(fingers: 2)])
    }

    func testTheSameFramesFireTheSameWithAndWithoutAStep() {
        rules([.trackpadTap(fingers: 4), .trackpadSwipe(fingers: 3, direction: .up)])
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        play(from: 0)
        let plain = fired.value
        XCTAssertEqual(plain, [.trackpadTap(fingers: 4), .trackpadSwipe(fingers: 3, direction: .up)])

        for step in GestureCheckPlan.standard where !step.arm.isEmpty {
            fired.set([])
            check(step.arm)
            play(from: 100)
            XCTAssertEqual(fired.value, plain, step.id)
        }
        fired.set([])
        check(everything)
        play(from: 200)
        XCTAssertEqual(fired.value, plain, "everything armed in the check")
        check([])
        fired.set([])
        play(from: 300)
        XCTAssertEqual(fired.value, plain, "and after the check")
        XCTAssertFalse(tapsRunning.mouse)
    }

    /// "Never read the buttons when no small tap is armed" stays true: with the window closed, a tap step of the
    /// check reads no button.
    func testATapStepReadsNoButtonWhileTheWindowIsClosed() {
        rules([.trackpadTap(fingers: 4)])
        check([.trackpadTap(fingers: 1), .trackpadTap(fingers: 2), .trackpadDoubleTap(fingers: 1), .trackpadClick(fingers: 3)])
        play(from: 0)
        XCTAssertEqual(buttons.reads.value, 0)
        XCTAssertEqual(fired.value, [.trackpadTap(fingers: 4)])
        XCTAssertFalse(tapsRunning.mouse)
    }
}
