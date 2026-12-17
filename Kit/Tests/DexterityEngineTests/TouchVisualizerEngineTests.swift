import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// Where touch visualizer updates go in tests: counted, kept.
final class CollectingFeed: TouchObserving {
    let updates = Atomic<[TouchVisualizerUpdate]>([])
    func post(_ update: TouchVisualizerUpdate) { updates.set(updates.value + [update]) }
}

/// The engine's side of the touch visualizer (#54, ADR-0037), with a fake trackpad module: the window turns it
/// on and off, the module holds the feed only while it may read, updates reach the window on main, and the
/// engine says what it did with each gesture.
final class TouchVisualizerEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private var context: ModuleContext { h.trackpad.context! }
    private let tap4 = Trigger.trackpadTap(fingers: 4)

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        engine.start()
        engine.frontApp.bundleID.set("test.front")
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

    private var holdsFeed: Bool { h.trackpad.touchObserver === engine.touchFeed }

    func testNothingIsHandedOverUntilTheWindowAsks() {
        XCTAssertNil(h.trackpad.touchObserver)
        XCTAssertFalse(h.trackpad.touchObserverCalls.contains(true), "closed: the module never got the feed")
        XCTAssertEqual(engine.touchFeed.posted.value, 0)
    }

    func testOpenAndClose() {
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: .ui), .ok)
        XCTAssertTrue(holdsFeed)
        XCTAssertEqual(engine.execute(.setTouchVisualizer(active: false), from: .ui), .ok)
        XCTAssertNil(h.trackpad.touchObserver)
    }

    func testOnlyTheAppsWindowMayWatchTouches() {
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertEqual(engine.execute(.setTouchVisualizer(active: true), from: transport, confirmed: true),
                           .denied(reason: "\(transport.rawValue) may not: Show live finger positions in the Touch Visualizer"))
            XCTAssertNil(h.trackpad.touchObserver, "\(transport)")
        }
    }

    func testModuleOffTakesItBackAndOnGivesItAgain() {
        engine.execute(.setTouchVisualizer(active: true), from: .ui)
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
        XCTAssertNil(h.trackpad.touchObserver)
        XCTAssertFalse(engine.touchVisualizerActive)
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: true), from: .ui), .ok)
        XCTAssertTrue(holdsFeed, "the window is still open: a started module gets the feed again")
    }

    func testSleepStopsAndWakeResumes() {
        engine.execute(.setTouchVisualizer(active: true), from: .ui)
        let center = NSWorkspace.shared.notificationCenter
        for (sleep, wake) in [(NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
                              (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
                              (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)] {
            center.post(name: sleep, object: nil)
            XCTAssertNil(h.trackpad.touchObserver, sleep.rawValue)
            center.post(name: wake, object: nil)
            XCTAssertTrue(holdsFeed, wake.rawValue)
        }
        // Waking while the window is closed hands nothing over.
        engine.execute(.setTouchVisualizer(active: false), from: .ui)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertNil(h.trackpad.touchObserver)
    }

    func testQuitTakesItBack() {
        engine.execute(.setTouchVisualizer(active: true), from: .ui)
        engine.stop()
        XCTAssertNil(h.trackpad.touchObserver)
    }

    func testWithoutATouchModuleItFails() {
        let harness = EngineHarness(withTouchModule: false)
        defer { harness.tearDown() }
        harness.engine.start()
        XCTAssertEqual(harness.engine.execute(.setTouchVisualizer(active: true), from: .ui), .failed(message: "No touch module"))
    }

    private func update(session: Int, verdict: TouchVerdict?) -> TouchVisualizerUpdate {
        TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)]), device: nil,
                              session: session, touching: true, fingers: 1,
                              latest: verdict.map { SessionVerdict(session: session, fingers: 1, verdict: $0) })
    }

    func testUpdatesReachTheWindowOnMainNewestFirstAndOnlyWhileOpen() {
        let received = expectation(description: "delivered")
        var seen: [Int] = []
        engine.onTouchVisualizer = { update in
            XCTAssertTrue(Thread.isMainThread)
            seen.append(update.session)
            received.fulfill()
        }
        engine.execute(.setTouchVisualizer(active: true), from: .ui)
        let feed = engine.touchFeed
        // The input thread posts three frames before main gets to them: only the newest arrives.
        DispatchQueue.global().sync {
            for session in 1...3 { feed.post(update(session: session, verdict: nil)) }
        }
        wait(for: [received], timeout: 5)
        XCTAssertEqual(seen, [3])

        // Closed: whatever was on its way is dropped.
        feed.post(update(session: 4, verdict: nil))
        engine.execute(.setTouchVisualizer(active: false), from: .ui)
        let quiet = expectation(description: "nothing more")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { quiet.fulfill() }
        wait(for: [quiet], timeout: 5)
        XCTAssertEqual(seen, [3])
    }

    func testAGestureWithoutAnArmedRuleGetsItsReasonFromTheRules() {
        setRules([Rule(name: "Quit", enabled: false, trigger: .trackpadTap(fingers: 4, zone: .upper), actions: [.quitFrontApp])])
        let received = expectation(description: "delivered")
        var verdict: TouchVerdict?
        engine.onTouchVisualizer = { update in
            verdict = update.latest?.verdict
            received.fulfill()
        }
        engine.execute(.setTouchVisualizer(active: true), from: .ui)
        engine.touchFeed.post(update(session: 1, verdict: .unarmed(.trackpadTap(fingers: 4, zone: .topRight), nil)))
        wait(for: [received], timeout: 5)
        XCTAssertEqual(verdict, .unarmed(.trackpadTap(fingers: 4, zone: .topRight), .ruleOff(rule: "Quit")))
    }

    // MARK: - What the engine did (input thread in real life; the context's calls are the same)

    func testFiringSaysWhatCameOfIt() {
        setRules([Rule(name: "Hide", trigger: tap4, actions: [.hideFrontApp]),
                  Rule(name: "Mail only", trigger: .trackpadTap(fingers: 3), onlyInApps: ["com.apple.mail"], actions: [.hideFrontApp])])
        XCTAssertEqual(context.fireExplained(tap4), Fired(accepted: true, outcome: .ran(rule: "Hide")))
        XCTAssertEqual(context.fireExplained(.trackpadTap(fingers: 3)), Fired(accepted: false, outcome: .onlyInOtherApps))
        XCTAssertEqual(context.fireExplained(.trackpadTap(fingers: 5)), Fired(accepted: false, outcome: .noRule))

        engine.execute(.setPaused(paused: true), from: .ui)
        XCTAssertEqual(context.fireExplained(tap4), Fired(accepted: false, outcome: .paused))
        engine.execute(.setPaused(paused: false), from: .ui)

        var settings = engine.settings
        settings.excludedApps = ["test.front"]
        h.store.save(settings)
        engine.execute(.reloadConfig, from: .ui)
        XCTAssertEqual(context.fireExplained(tap4), Fired(accepted: false, outcome: .appExcluded))
        // The plain call, as when the visualizer is closed: the same answer, no reason worked out.
        XCTAssertFalse(context.fire(tap4))
    }

    func testASlideSaysWhatCameOfIt() {
        let edge = Trigger.trackpadEdgeSlide(edge: .right)
        setRules([Rule(name: "Volume", trigger: edge, actions: [.adjustLevel(level: .volume)])])
        engine.execute(.setPaused(paused: true), from: .ui)
        XCTAssertEqual(context.beginContinuousExplained(edge, device: 1), Fired(accepted: false, outcome: .paused))
        engine.execute(.setPaused(paused: false), from: .ui)
        XCTAssertEqual(context.beginContinuousExplained(.trackpadEdgeSlide(edge: .left), device: 1),
                       Fired(accepted: false, outcome: .noRule))
        XCTAssertEqual(context.beginContinuousExplained(edge, device: 1), Fired(accepted: true, outcome: .ran(rule: "Volume")))
        context.continuousEnded(device: 1)
        engine.slider.waitForPointer()
    }

    // MARK: - Recording names (#54)

    func testARecordingIsNamedByItsLabel() throws {
        XCTAssertEqual(engine.execute(.startTouchRecording(label: "Edge Left ↑ up!"), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.recordingLabel, .some("Edge Left ↑ up!"), "the label goes into the header as it was typed")
        h.trackpad.recordingToReturn = TouchRecording(expected: nil, note: "Edge Left ↑ up!", frames: [
            TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.99, y: 0.3)])
        ])
        guard case .recordingSaved(let path) = engine.execute(.stopTouchRecording, from: .ui) else { return XCTFail("not saved") }
        XCTAssertTrue(path.hasSuffix("-edge-left-up.dexterity-touches.jsonl"), path)
        XCTAssertEqual(URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL,
                       h.store.recordingsDirectory.standardizedFileURL)

        engine.execute(.startTouchRecording(label: "../../x"), from: .ui)
        h.trackpad.recordingToReturn = TouchRecording(expected: nil, note: "../../x", frames: [])
        guard case .recordingSaved(let other) = engine.execute(.stopTouchRecording, from: .ui) else { return XCTFail("not saved") }
        XCTAssertTrue(other.hasSuffix("-x.dexterity-touches.jsonl"), other)
        XCTAssertEqual(URL(fileURLWithPath: other).deletingLastPathComponent().standardizedFileURL,
                       h.store.recordingsDirectory.standardizedFileURL, "a label never leaves the recordings folder")
    }
}

/// The real trackpad module with a fake device (#54): the visualizer is an observer. Whether it watches or
/// not, the same frames fire the same triggers and ask the same slides; while it does not watch, nothing
/// is posted.
final class TrackpadModuleVisualizerTests: XCTestCase {
    private enum Seen: Equatable {
        case fired(Trigger)
        case begin(Trigger)
        case ended
    }

    private var backend: FakeMultitouchBackend!
    private var router: FrameRouter!
    private var module: TrackpadModule!
    private var input: InputThread!
    private var folder: URL!
    private let seen = Atomic<[Seen]>([])
    /// What the engine answers to a trigger, explained.
    private let outcome = Atomic<FireOutcome>(.ran(rule: "R"))

    override func setUp() {
        backend = FakeMultitouchBackend()
        router = FrameRouter()
        backend.router = router
        module = TrackpadModule(source: MultitouchSource(backend: backend, router: router, scheduler: FakeScheduler()))
        input = InputThread()
        input.startAndWait()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let seen = self.seen, outcome = self.outcome
        let context = ModuleContext(
            inputThread: input,
            settings: ModuleSettings(),
            hidRemaps: HIDRemapController(markerURL: folder.appendingPathComponent("marker"), hidutil: NoHIDUtil(),
                                          currentBoot: { nil }),
            fire: { trigger, _ in seen.set(seen.value + [.fired(trigger)]); return true },
            continuous: ModuleContext.ContinuousHandler(
                begin: { trigger, _ in seen.set(seen.value + [.begin(trigger)]); return true },
                changed: { _, _ in },
                ended: { _ in seen.set(seen.value + [.ended]) }
            ),
            explained: ModuleContext.ExplainedHandler(
                fire: { trigger in
                    seen.set(seen.value + [.fired(trigger)])
                    return Fired(accepted: outcome.value.ran, outcome: outcome.value)
                },
                begin: { trigger, _ in
                    seen.set(seen.value + [.begin(trigger)])
                    return Fired(accepted: true, outcome: .ran(rule: "Volume"))
                }
            ),
            statusChanged: {}
        )
        backend.present = [.init(key: 10)]
        XCTAssertTrue(module.start(context: context))
        module.rulesDidChange(RuleIndex(rules: [
            Rule(name: "Hide", trigger: .trackpadTap(fingers: 4), actions: [.hideFrontApp]),
            Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume)])
        ], excludedApps: []), settings: AppSettings())
        settle()
    }

    override func tearDown() {
        module.stop()
        input.performSync {}
        input.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle() { input.performSync {} }

    private func send(_ touches: [TouchPoint], at time: Double) {
        guard let pointer = backend.outstanding.first(where: { $0.value == 10 }).map({ UnsafeMutableRawPointer(bitPattern: $0.key)! }),
              let route = router.route(for: pointer) else { return XCTFail("no route") }
        route.sink(TouchFrame(timestamp: time, touches: touches, device: route.device))
    }

    private func fingers(_ count: Int, x: Double = 0.3, dx: Double = 0) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0, x: x + Double($0) * 0.05 + dx, y: 0.5) }
    }

    /// A 4-finger tap (a rule), a 3-finger tap (none), a slide on the right edge (a rule), pointing.
    /// Returns the number of frames sent.
    @discardableResult
    private func play(from start: Double) -> Int {
        var t = start
        var count = 0
        func frame(_ touches: [TouchPoint]) {
            send(touches, at: t)
            t += 0.02
            count += 1
        }
        frame(fingers(4)); frame(fingers(4)); frame([])
        frame(fingers(3)); frame(fingers(3)); frame([])
        for i in 0..<10 { frame([TouchPoint(id: 9, x: 0.99, y: 0.2 + Double(i) * 0.02)]) }
        frame([])
        for i in 0..<5 { frame([TouchPoint(id: 7, x: 0.5 + Double(i) * 0.03, y: 0.5)]) }
        frame([])
        settle()
        return count
    }

    private var watching: Bool { input.performSync { [module] in module!.isWatching } }

    func testWatchingChangesNothingThatFires() {
        play(from: 0)
        let closed = seen.value
        XCTAssertEqual(closed, [.fired(.trackpadTap(fingers: 4)), .begin(.trackpadEdgeSlide(edge: .right)), .ended])

        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        XCTAssertTrue(watching)
        seen.set([])
        let frames = play(from: 10)
        XCTAssertEqual(seen.value, closed, "the same calls, in the same order, as with the window closed")
        XCTAssertEqual(feed.updates.value.count, frames, "one update per frame")

        // Verdicts: the rule ran; a 3-finger tap with no rule; the slide; pointing.
        let verdicts = Dictionary(feed.updates.value.compactMap { $0.latest }.map { ($0.session, $0.verdict) },
                                  uniquingKeysWith: { _, last in last })
        XCTAssertEqual(verdicts.keys.sorted(), [1, 2, 3, 4])
        XCTAssertEqual(verdicts[1], .handled(.trackpadTap(fingers: 4), .ran(rule: "R")))
        XCTAssertEqual(verdicts[2]?.trigger, .trackpadTap(fingers: 3, zone: .bottomLeft))
        XCTAssertEqual(verdicts[3], .handled(.trackpadEdgeSlide(edge: .right), .ran(rule: "Volume")))
        guard case .nothing(1, let misses)? = verdicts[4] else { return XCTFail("\(String(describing: verdicts[4]))") }
        XCTAssertEqual(misses.map(\.kind), [.edgeSlide])
        XCTAssertEqual(feed.updates.value.last?.device?.kind, .magicTrackpad, "named by kind, nothing else")
    }

    func testNothingIsPostedWhileClosed() {
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        module.setTouchObserver(nil)
        settle()
        XCTAssertFalse(watching)
        play(from: 0)
        XCTAssertTrue(feed.updates.value.isEmpty)
    }

    func testAStoppedModuleWatchesNothing() {
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        module.stop()
        settle()
        XCTAssertFalse(watching)
        // A stopped module ignores the feed: the engine hands it over again after a start.
        module.setTouchObserver(feed)
        settle()
        XCTAssertFalse(watching)
    }

    func testTheEnginesAnswerIsTheVerdict() {
        outcome.set(.paused)
        let feed = CollectingFeed()
        module.setTouchObserver(feed)
        settle()
        send(fingers(4), at: 0)
        send(fingers(4), at: 0.05)
        send([], at: 0.1)
        settle()
        XCTAssertEqual(feed.updates.value.last?.latest?.verdict, .handled(.trackpadTap(fingers: 4), .paused))
    }
}
