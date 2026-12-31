import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// The windows of a window switch, in memory (#88). Never this Mac's real windows: `list` answers what the test says,
/// optionally after a gate, and `raise` only writes down what it was asked.
final class FakeWindowList: WindowListing {
    private let lock = NSLock()
    private var queued: [(entries: [WindowSwitchEntry], gate: DispatchSemaphore?)] = []
    private var listCount = 0
    private var raisedEntries: [WindowSwitchEntry] = []
    private var tokensListed: [UInt64] = []
    private var tokensForgotten: [UInt64] = []
    private var tokensRaised: [UInt64] = []
    /// Raising waits for this, when set: a hung app.
    var raiseGate: DispatchSemaphore?
    /// Signalled when a raise begins, before it waits for the gate.
    let raiseStarted = DispatchSemaphore(value: 0)
    var defaultEntries: [WindowSwitchEntry] = []
    var raiseResult = true

    /// The next call of `list` answers `entries`, after `gate` is signalled if there is one.
    func next(_ entries: [WindowSwitchEntry], gate: DispatchSemaphore? = nil) {
        lock.lock(); queued.append((entries, gate)); lock.unlock()
    }

    var listCalls: Int { lock.lock(); defer { lock.unlock() }; return listCount }
    var raised: [WindowSwitchEntry] { lock.lock(); defer { lock.unlock() }; return raisedEntries }

    var listed: [UInt64] { lock.lock(); defer { lock.unlock() }; return tokensListed }
    var forgotten: [UInt64] { lock.lock(); defer { lock.unlock() }; return tokensForgotten }
    var raisedTokens: [UInt64] { lock.lock(); defer { lock.unlock() }; return tokensRaised }

    /// "list:N" when a list of token N finished, "forget:N@queue" when it was forgotten, in order.
    private var eventLog: [String] = []
    var events: [String] { lock.lock(); defer { lock.unlock() }; return eventLog }

    func forget(token: UInt64) {
        let queue = String(cString: __dispatch_queue_get_label(nil))
        lock.lock()
        tokensForgotten.append(token)
        eventLog.append("forget:\(token)@\(queue)")
        lock.unlock()
    }

    func list(token: UInt64) -> [WindowSwitchEntry] {
        lock.lock()
        listCount += 1
        tokensListed.append(token)
        let call = queued.isEmpty ? (entries: defaultEntries, gate: nil) : queued.removeFirst()
        lock.unlock()
        call.gate?.wait()
        lock.lock(); eventLog.append("list:\(token)"); lock.unlock()
        return call.entries
    }

    func raise(_ entry: WindowSwitchEntry, token: UInt64) -> Bool {
        raiseStarted.signal()
        raiseGate?.wait()
        lock.lock()
        raisedEntries.append(entry)
        tokensRaised.append(token)
        let result = raiseResult
        lock.unlock()
        return result
    }

    static func windows(_ count: Int, prefix: String = "Secret title") -> [WindowSwitchEntry] {
        // In small typed steps: CI's compiler gives up on it as one expression.
        (0..<count).map { (i: Int) -> WindowSwitchEntry in
            let number = UInt32(100 + i)
            let pid = Int32(500 + i)
            let frame = CGRect(x: CGFloat(10 * i), y: 10, width: 400, height: 300)
            return WindowSwitchEntry(windowNumber: number, pid: pid, appName: "App \(i)", bundleID: "test.app\(i)",
                                     title: "\(prefix) \(i)", frame: frame)
        }
    }
}

/// Switching windows through the engine (#88, ADR-0044): the list, the panel, the steps, the lift and every other end.
/// Fakes only: no real window is listed or raised, no real level or pointer touched.
final class SwitchWindowsEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let pointer = FakePointer()
    private let levels = FakeLevels()
    private let list = FakeWindowList()
    private var clock = SliderClock()
    private var states: [WindowSwitchPanelState] = []

    private let lifting = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)
    private let resting = Trigger.trackpadSlide(fingers: 4, axis: .vertical)
    private let turning = Trigger.trackpadTurn(fingers: 3)
    private let edgeWindows = Trigger.trackpadEdgeSlide(edge: .right)
    private let edgeLevel = Trigger.trackpadEdgeSlide(edge: .left)

    private func makeHarness(timing: Slider.Timing = Slider.Timing(watchdogInterval: 3600)) -> EngineHarness {
        let clock = self.clock
        return EngineHarness(levels: levels, pointer: pointer, windowList: list, sliderTiming: timing, monotonicNow: { clock.now })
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
        setRules()
    }

    private func setRules() {
        for old in engine.ruleFile.rules {
            XCTAssertEqual(engine.execute(.deleteRule(id: old.id), from: .ui), .ok)
        }
        let rules = [
            Rule(name: "Lift", trigger: lifting, actions: [.switchWindows(style: .windows, pick: .lift)]),
            Rule(name: "Rest", trigger: resting, actions: [.switchWindows(style: .windows, pick: .rest)]),
            Rule(name: "Turn", trigger: turning, actions: [.switchWindows(style: .windows, pick: .lift)]),
            Rule(name: "Edge windows", trigger: edgeWindows, actions: [.switchWindows(style: .windows, pick: .lift)]),
            Rule(name: "Edge level", trigger: edgeLevel, actions: [.adjustLevel(level: .brightness)])
        ]
        for rule in rules { XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok) }
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func drainMain() {
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    /// Everything queued has run: lists built (not gated ones), panel states delivered, raises made.
    private func settle() {
        engine.slider.listQueue.sync(flags: .barrier) {}
        engine.slider.waitForPointer()
        engine.slider.waitForLevels()
        drainMain()
        engine.slider.waitForWindows()
        drainMain()
    }

    @discardableResult
    private func begin(_ trigger: Trigger, device: Int? = 1) -> Bool {
        let began = context.beginContinuous(trigger, device: device)
        settle()
        return began
    }

    private func move(to progress: Double, device: Int? = 1) {
        context.continuousChanged(device: device, progress: progress)
        settle()
    }

    private func lift(device: Int? = 1) {
        context.continuousEnded(device: device, reason: .lifted)
        settle()
    }

    private var selected: Int? {
        if case .open(_, let index, _)? = states.last { return index }
        return nil
    }

    private func assertOneClose(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        settle()
        XCTAssertEqual(states.last, .closed, message, file: file, line: line)
        XCTAssertEqual(states.filter { $0 == .closed }.count, 1, "\(message): closed once", file: file, line: line)
        XCTAssertFalse(engine.slider.isSliding, message, file: file, line: line)
        XCTAssertTrue(list.raised.isEmpty, "\(message): nothing raised", file: file, line: line)
        XCTAssertFalse(engine.slider.retainsWindowList, "\(message): no window title is kept", file: file, line: line)
        if let token = list.listed.last {
            XCTAssertTrue(list.forgotten.contains(token), "\(message): what the list learned is dropped", file: file, line: line)
        }
    }

    // MARK: - The panel follows, a lift picks

    func testTheListOpensWithTheFrontWindowSelectedAndTheSelectionFollowsTheFingers() {
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(states, [.open(windows: list.defaultEntries, selected: 0, axis: .horizontal)])
        XCTAssertEqual(list.listCalls, 1)
        move(to: 0.125)
        XCTAssertEqual(selected, 1)
        move(to: 0.25)
        XCTAssertEqual(selected, 2)
        move(to: 0.2)
        XCTAssertEqual(selected, 2, "a step is a step: not yet a quarter back")
        move(to: 0.1)
        XCTAssertEqual(selected, 1, "back across a step: back at once")
        move(to: 0.25)
        XCTAssertEqual(selected, 2)
        XCTAssertTrue(list.raised.isEmpty, "nothing is picked while the fingers go on")
        lift()
        XCTAssertEqual(states.last, .closed)
        XCTAssertEqual(list.raised, [list.defaultEntries[2]])
        XCTAssertFalse(engine.slider.isSliding)
    }

    func testTheSelectionStopsAtBothEndsOfTheList() {
        list.defaultEntries = FakeWindowList.windows(3)
        XCTAssertTrue(begin(lifting))
        move(to: 1)
        XCTAssertEqual(selected, 2)
        move(to: 0.875)
        XCTAssertEqual(selected, 1, "one step back from the overshoot moves at once")
        move(to: -1)
        XCTAssertEqual(selected, 0)
        lift()
        XCTAssertTrue(list.raised.isEmpty, "the front window: nothing changes")
    }

    func testLiftingOnTheFrontWindowChangesNothing() {
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        move(to: 0)
        lift()
        XCTAssertEqual(states.last, .closed)
        XCTAssertTrue(list.raised.isEmpty)
    }

    func testThePanelLiesAlongTheGesturesAxis() {
        for (trigger, axis) in [(lifting, SlideAxis.horizontal), (resting, .vertical), (turning, .horizontal), (edgeWindows, .vertical)] {
            states = []
            XCTAssertTrue(begin(trigger), "\(trigger)")
            XCTAssertEqual(states.first, .open(windows: list.defaultEntries, selected: 0, axis: axis), "\(trigger)")
            lift()
        }
    }

    func testAnEdgeSlideThatSwitchesWindowsStillHoldsThePointerAndReleasesIt() {
        XCTAssertTrue(begin(edgeWindows))
        XCTAssertTrue(pointer.isHeld)
        move(to: 0.125)
        lift()
        XCTAssertFalse(pointer.isHeld)
        XCTAssertEqual(list.raised, [list.defaultEntries[1]])
        // A slide with fingers holds nothing.
        XCTAssertTrue(begin(lifting))
        XCTAssertFalse(pointer.isHeld)
        lift()
        XCTAssertEqual(pointer.counts.holds, 1)
    }

    func testNoLevelIsTouchedWhileWindowsAreSwitched() {
        levels.set(.brightness, 0.5)
        let reads = levels.reads
        XCTAssertTrue(begin(lifting))
        move(to: 0.5)
        lift()
        XCTAssertTrue(levels.writes.isEmpty)
        XCTAssertEqual(levels.reads, reads, "no level is even read")
    }

    // MARK: - pick: rest

    func testRestPicksOnlyAfterTheSelectionStoodStillForAThirdOfASecond() {
        XCTAssertTrue(begin(resting))
        clock.advance(1)
        move(to: 0.25)
        clock.advance(0.299)
        lift()
        XCTAssertTrue(list.raised.isEmpty, "0.299 s: still moving, cancelled")

        XCTAssertTrue(begin(resting))
        clock.advance(1)
        move(to: 0.25)
        clock.advance(0.3)
        lift()
        XCTAssertEqual(list.raised, [list.defaultEntries[2]], "0.3 s: rested, picked")
    }

    func testEachChangeRestartsTheRest() {
        XCTAssertTrue(begin(resting))
        clock.advance(1)
        move(to: 0.25)
        clock.advance(0.25)
        move(to: 0.375)
        clock.advance(0.25)
        lift()
        XCTAssertTrue(list.raised.isEmpty, "0.25 s after the last change")
        XCTAssertEqual(states.last, .closed)
    }

    func testRestOnTheFrontWindowPicksNothingEither() {
        XCTAssertTrue(begin(resting))
        clock.advance(5)
        lift()
        XCTAssertTrue(list.raised.isEmpty)
    }

    // MARK: - Every end that is not a lift cancels

    private func swallowedEscape() -> Bool {
        context.fire(.keyboardShortcut(combo: KeyCombo(key: "escape", modifiers: [])), reportUnmatched: false)
    }

    /// Each end begins its own slide, moves to the third window, ends it its way and checks: the panel was open,
    /// closed exactly once, nothing raised, the slide is over; a lift after it picks nothing either.
    func testEveryEndThatIsNotALiftCancelsOnceAndClosesThePanel() {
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
            }),
            ("escape", { XCTAssertTrue(self.swallowedEscape(), "Escape is not passed on while the panel is open") })
        ]
        for (name, end) in ends {
            h.tearDown()
            clock = SliderClock()
            list.defaultEntries = FakeWindowList.windows(5)
            h = makeHarness()
            start()
            XCTAssertTrue(begin(lifting), name)
            move(to: 0.25)
            XCTAssertEqual(selected, 2, name)
            end()
            assertOneClose(name)
            // The fingers lift afterwards, or go on moving: still nothing.
            context.continuousChanged(device: 1, progress: 0.5)
            context.continuousEnded(device: 1, reason: .lifted)
            settle()
            XCTAssertTrue(list.raised.isEmpty, "\(name): a lift after the end picks nothing")
            XCTAssertEqual(states.filter { $0 == .closed }.count, 1, "\(name): not closed twice")
        }
    }

    func testEscapeIsPassedOnWhenNoWindowSwitchIsOpen() {
        XCTAssertFalse(swallowedEscape(), "nothing open")
        XCTAssertTrue(begin(edgeLevel))
        XCTAssertFalse(swallowedEscape(), "a level slide is not cancelled by it")
        context.continuousEnded(device: 1, reason: .lifted)
        settle()
        XCTAssertTrue(begin(lifting))
        XCTAssertTrue(swallowedEscape())
        XCTAssertFalse(swallowedEscape(), "once only")
        XCTAssertFalse(context.fire(.keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.cmd])), reportUnmatched: false))
    }

    func testALiftWaitingForItsCommitIsCancelledByAPause() {
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        // The lift decides to pick; main has not committed yet when the pause comes.
        context.continuousEnded(device: 1, reason: .lifted)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        settle()
        XCTAssertTrue(list.raised.isEmpty, "the pause came before main committed: cancelled")
        _ = engine.execute(.setPaused(paused: false), from: .ui)
    }

    // MARK: - The list is ready before, during or after the lift

    func testStepsCountedBeforeTheListIsReadyAreNotLost() {
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(10), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        context.continuousChanged(device: 1, progress: 0.25)
        context.continuousChanged(device: 1, progress: 0.5)
        context.continuousChanged(device: 1, progress: 0.375)
        drainMain()
        XCTAssertTrue(states.isEmpty, "no panel before the list")
        gate.signal()
        settle()
        XCTAssertEqual(selected, 3, "the steps of the frames before were walked through the list")
        lift()
        XCTAssertEqual(list.raised, [FakeWindowList.windows(10)[3]])
    }

    func testAListThatComesAfterTheLiftInTimeStillPicks() {
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(10), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        context.continuousChanged(device: 1, progress: 0.25)
        context.continuousEnded(device: 1, reason: .lifted)
        clock.advance(0.9)
        drainMain()
        XCTAssertTrue(list.raised.isEmpty, "waiting for the list")
        gate.signal()
        settle()
        XCTAssertEqual(list.raised, [FakeWindowList.windows(10)[2]])
        XCTAssertTrue(states.isEmpty || states.last == .closed, "the panel was never shown after the lift")
    }

    func testAListThatComesMoreThanASecondAfterTheLiftIsTooLate() {
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(10), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        context.continuousChanged(device: 1, progress: 0.25)
        context.continuousEnded(device: 1, reason: .lifted)
        clock.advance(1.01)
        gate.signal()
        settle()
        XCTAssertTrue(list.raised.isEmpty)
        XCTAssertFalse(engine.slider.isSliding)
    }

    func testAListThatNeverComesLeavesNothingBehind() {
        h.tearDown()
        h = makeHarness(timing: Slider.Timing(watchdogInterval: 3600, listDeadline: 0.1))
        start()
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(10), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        context.continuousChanged(device: 1, progress: 0.25)
        context.continuousEnded(device: 1, reason: .lifted)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(swallowedEscape(), "the waiting lift expired: Escape is passed on again")
        gate.signal()
        settle()
        XCTAssertTrue(list.raised.isEmpty)
        // And the next one works.
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        lift()
        XCTAssertEqual(list.raised, [list.defaultEntries[1]])
    }

    func testASecondSlideBeginningWhileTheFirstListIsStillBeingBuilt() {
        let gate = DispatchSemaphore(value: 0)
        let first = FakeWindowList.windows(4, prefix: "First")
        let second = FakeWindowList.windows(6, prefix: "Second")
        list.next(first, gate: gate)
        list.next(second)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        context.continuousChanged(device: 1, progress: 0.125)
        context.continuousEnded(device: 1, reason: .lifted)
        // The first list is being built (and is held at its gate); its slide lifted and waits for it.
        let started = expectation(description: "the first list is being built")
        DispatchQueue.global().async {
            while self.list.listCalls < 1 { usleep(1000) }
            started.fulfill()
        }
        wait(for: [started], timeout: 10)
        // The next slide begins.
        XCTAssertTrue(context.beginContinuous(turning, device: 1))
        // The second slide's own list is not held up by the first one's.
        let deadline = Date().addingTimeInterval(5)
        while states.last != .open(windows: second, selected: 0, axis: .horizontal), Date() < deadline { drainMain() }
        XCTAssertEqual(states.last, .open(windows: second, selected: 0, axis: .horizontal))
        gate.signal()
        settle()
        XCTAssertEqual(states.last, .open(windows: second, selected: 0, axis: .horizontal), "the first list is dropped")
        XCTAssertTrue(list.raised.isEmpty, "the first slide never picks: it is not the newest")
        move(to: 0.25)
        lift()
        XCTAssertEqual(list.raised, [second[2]])
        XCTAssertEqual(list.listCalls, 2)
    }

    func testALevelSlideRightAfterAWindowSlideAndTheOtherWayRound() {
        levels.set(.brightness, 0.5)
        // Windows, then a level.
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        lift()
        XCTAssertEqual(list.raised, [list.defaultEntries[1]])
        XCTAssertTrue(begin(edgeLevel))
        move(to: 0.1)
        XCTAssertEqual(levels.value(.brightness), 0.6, accuracy: 1e-9)
        XCTAssertEqual(states.last, .closed, "no panel for a level")
        context.continuousEnded(device: 1, reason: .lifted)
        settle()
        XCTAssertFalse(pointer.isHeld)
        // A level, then windows.
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(selected, 0)
        move(to: 0.25)
        XCTAssertEqual(levels.value(.brightness), 0.6, accuracy: 1e-9, "the windows slide leaves the level alone")
        lift()
        XCTAssertEqual(list.raised.last, list.defaultEntries[2])
        // One slide at a time, whichever it is.
        XCTAssertTrue(begin(lifting))
        XCTAssertFalse(begin(edgeLevel, device: 2))
        XCTAssertFalse(begin(turning, device: 2))
        lift()
    }

    // MARK: - Windows that vanish, no windows, no permission

    func testAWindowThatVanishedMeansNothingHappens() {
        list.raiseResult = false
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        lift()
        XCTAssertEqual(list.raised, [list.defaultEntries[1]], "tried once")
        XCTAssertEqual(states.last, .closed)
        XCTAssertFalse(engine.slider.isSliding)
        XCTAssertTrue(begin(lifting), "and the next slide works")
        lift()
    }

    func testNoWindowAndOneWindow() {
        list.defaultEntries = []
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(states.last, .open(windows: [], selected: 0, axis: .horizontal))
        move(to: 1)
        lift()
        XCTAssertTrue(list.raised.isEmpty)
        list.defaultEntries = FakeWindowList.windows(1)
        XCTAssertTrue(begin(lifting))
        move(to: 1)
        XCTAssertEqual(selected, 0)
        lift()
        XCTAssertTrue(list.raised.isEmpty)
    }

    func testWithoutTheAccessibilityPermissionThePanelSaysSoAndNothingIsPicked() {
        h.permissions.trusted = false
        XCTAssertTrue(begin(lifting), "the slide begins")
        XCTAssertEqual(states, [.needsAccessibility(axis: .horizontal)])
        AccessibilityPane.$override.withValue(.accessibility) {
            XCTAssertEqual(WindowSwitchPanelState.accessibilityMessage, "Dexterity needs the “Accessibility” permission to switch windows.")
        }
        XCTAssertEqual(list.listCalls, 0, "no window is even listed without the permission")
        move(to: 0.5)
        lift()
        XCTAssertTrue(list.raised.isEmpty)
        XCTAssertEqual(states.last, .closed)
        h.permissions.trusted = true
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(list.listCalls, 1)
        lift()
    }

    // MARK: - Not a way to run it

    func testARuleThatSwitchesWindowsCannotBeRunByNameOrAsAnAction() {
        guard case .failed = engine.execute(.runRule(name: "Lift"), from: .ui) else { return XCTFail("ran") }
        let sentinel = Action.openApp(bundleID: "test.sentinel")
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [.switchWindows(style: .windows, pick: .lift), sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        XCTAssertEqual(h.handler.take(), [sentinel], "a window switch is never a one-off")
        settle()
        XCTAssertEqual(list.listCalls, 0)
        XCTAssertTrue(list.raised.isEmpty)
        // Under a trigger that fires once it is never armed.
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "Odd", trigger: .trackpadTap(fingers: 4), actions: [.switchWindows(style: .windows, pick: .lift)])), from: .ui), .ok)
        XCTAssertFalse(context.fire(.trackpadTap(fingers: 4)))
        settle()
        XCTAssertEqual(list.listCalls, 0)
    }

    func testNothingBeginsWhilePaused() {
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertFalse(begin(lifting))
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(list.listCalls, 0, "no list is made for a slide that does not begin")
        XCTAssertTrue(begin(lifting))
        lift()
    }

    func testTheVisualizerLearnsThatItSwitchesWindowsButNotWhich() {
        let fired = context.beginContinuousExplained(lifting, device: 1)
        XCTAssertTrue(fired.accepted)
        XCTAssertTrue(fired.switchesWindows)
        context.continuousEnded(device: 1)
        settle()
        let level = context.beginContinuousExplained(edgeLevel, device: 1)
        XCTAssertTrue(level.accepted)
        XCTAssertFalse(level.switchesWindows)
        context.continuousEnded(device: 1)
        settle()
    }

    // MARK: - A window's title is private

    func testNoTitleIsLoggedStoredOrReported() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        var checked = 0
        for file in ["DexterityEngine/Actions/Slider.swift", "DexterityEngine/Actions/WindowList.swift",
                     "DexterityCore/Windows/WindowSwitchSelection.swift", "DexterityEngine/Core/Engine.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("dexLog(") || line.contains("NSLog(") {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                checked += 1
                for word in ["title", "Title", "entry", "windows[", "appName", "list)"] {
                    XCTAssertFalse(line.contains(word), "\(file): \(line)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 1, "the scan sees the log lines")
        // The status the engine publishes carries no title while a switch is open.
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        XCTAssertFalse(engine.status.lastEvent.contains("Secret"))
        XCTAssertFalse("\(engine.status)".contains("Secret"))
        lift()
    }

    // MARK: - Built-in rule and saved rules

    func testTheReadyMadeRuleIsOffAndChangesNoSavedRules() throws {
        h.tearDown()
        h = EngineHarness(windowList: list)
        let mine = [Rule(name: "Mine", trigger: .trackpadSwipe(fingers: 5, direction: .left), actions: [.hideFrontApp])]
        try JSONEncoder().encode(RuleFile(profile: "default", rules: mine)).write(to: h.store.ruleFileURL("default"), options: .atomic)
        let before = try Data(contentsOf: h.store.ruleFileURL("default"))
        engine.start()
        let slide5 = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)
        XCTAssertEqual(engine.ruleFile.rules, mine, "the saved rules are as they were")
        XCTAssertEqual(try Data(contentsOf: h.store.ruleFileURL("default")), before, "and so is the file")
        XCTAssertTrue(RuleFile.readyMadeRules(missingFrom: engine.ruleFile.rules).contains { $0.trigger == slide5 })
        XCTAssertFalse(context.beginContinuous(slide5, device: 1), "arms nothing")
        XCTAssertEqual(list.listCalls, 0)
    }

    // MARK: - Review fixes (#88)

    func testEscapeIsTheAppsWhileTheListIsBeingBuiltAndAfterTheLift() {
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(5), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertFalse(swallowedEscape(), "no panel yet: the key goes to the app")
        XCTAssertTrue(engine.slider.isSliding, "and the switch goes on")
        gate.signal()
        settle()
        XCTAssertEqual(selected, 0, "the panel opens after all")
        context.continuousChanged(device: 1, progress: 0.125)
        context.continuousEnded(device: 1, reason: .lifted)
        XCTAssertFalse(swallowedEscape(), "after the lift too")
        settle()
        XCTAssertEqual(list.raised, [list.defaultEntries[1]], "the pick was not cancelled by it")
    }

    func testTheRaisedWindowIsOfTheListThatWasShownAndTheListIsDroppedAfterwards() {
        XCTAssertTrue(begin(lifting))
        let token = list.listed.last!
        move(to: 0.125)
        lift()
        XCTAssertEqual(list.raisedTokens, [token], "the entry is raised in its own list")
        XCTAssertTrue(list.forgotten.contains(token), "and dropped after being used")
    }

    func testAListThatIsReadyAfterTheSwitchEndedIsDropped() {
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(5), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        let token = waitForTheListToBegin()
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        gate.signal()
        settle()
        XCTAssertTrue(list.forgotten.contains(token))
        XCTAssertFalse(engine.slider.retainsWindowList)
        _ = engine.execute(.setPaused(paused: false), from: .ui)
    }

    /// Waits until the list queue has begun the (first, gated) list, however busy the Mac is, and gives its token.
    private func waitForTheListToBegin(file: StaticString = #filePath, line: UInt = #line) -> UInt64 {
        let deadline = Date().addingTimeInterval(10)
        while list.listed.isEmpty, Date() < deadline { usleep(1000) }
        guard let token = list.listed.last else {
            XCTFail("the list never began", file: file, line: line)
            return 0
        }
        return token
    }

    /// The raise block that has not started when the switch is cancelled raises nothing, whatever cancelled it.
    private func assertAQueuedRaiseIsDropped(by cancel: () -> Void, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let blocker = DispatchSemaphore(value: 0)
        engine.slider.raiseQueue.async { blocker.wait() }
        XCTAssertTrue(begin(lifting), message, file: file, line: line)
        move(to: 0.125)
        context.continuousEnded(device: 1, reason: .lifted)
        drainMain()   // main committed: the raise waits behind the blocker
        cancel()
        blocker.signal()
        settle()
        XCTAssertTrue(list.raised.isEmpty, "\(message): the queued raise was dropped", file: file, line: line)
        _ = engine.execute(.setPaused(paused: false), from: .ui)
    }

    func testARaiseThatWaitsInTheQueueIsDroppedByACancelOrANewerSlide() {
        assertAQueuedRaiseIsDropped(by: { _ = self.engine.execute(.setPaused(paused: true), from: .ui) }, "pause")
        assertAQueuedRaiseIsDropped(by: { self.engine.slider.endAll() }, "end all")
        assertAQueuedRaiseIsDropped(by: { XCTAssertTrue(self.context.beginContinuous(self.turning, device: 1)) }, "a newer slide")
        // A level slide begun later cancels it as well.
        context.continuousEnded(device: 1, reason: .interrupted)
        settle()
        assertAQueuedRaiseIsDropped(by: { XCTAssertTrue(self.context.beginContinuous(self.edgeLevel, device: 1)) }, "a level slide")
    }

    func testQuitDoesNotWaitOnMainForAnAppThatDoesNotAnswer() {
        let gate = DispatchSemaphore(value: 0)
        list.raiseGate = gate
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        context.continuousEnded(device: 1, reason: .lifted)
        drainMain()   // main commits, the raise starts on its queue
        XCTAssertEqual(list.raiseStarted.wait(timeout: .now() + 10), .success, "the raise has begun and hangs")
        let before = Date()
        engine.stop()
        XCTAssertLessThan(Date().timeIntervalSince(before), 2, "Quit gave up on the hung raise")
        gate.signal()
        engine.slider.waitForWindows(timeout: 5)
        list.raiseGate = nil
    }

    func testForgettingNeverRunsOnTheInputThreadOrMainAndNeverOvertakesItsList() {
        // Cancelled while the list is being built: the forget(s) come after the list finished, the last word is a forget.
        let gate = DispatchSemaphore(value: 0)
        list.next(FakeWindowList.windows(5), gate: gate)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        let token = waitForTheListToBegin()   // it is being built, gated
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        drainMain()
        Thread.sleep(forTimeInterval: 0.2)   // the early forget (async on the list queue) has run, the list is still gated
        gate.signal()
        settle()
        // The list's own block asks for the last forget, after the barrier above was already waiting for it: wait again
        // for what that block put behind the barrier (#203).
        settle()
        let mine = list.events.filter { $0.hasSuffix(":\(token)") || $0.contains("forget:\(token)@") }
        XCTAssertTrue(mine.last?.hasPrefix("forget:\(token)@") == true, "\(mine)")
        XCTAssertTrue(mine.contains("list:\(token)"))
        // After a pick, the raise queue lets go; every other forget is on the list queue.
        _ = engine.execute(.setPaused(paused: false), from: .ui)
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        lift()
        for event in list.events where event.hasPrefix("forget:") {
            XCTAssertTrue(event.hasSuffix("@app.dexterity.windowlist") || event.hasSuffix("@app.dexterity.windowraise"), event)
        }
    }

    func testARaiseOfAnOlderSlideIsNotMadeOnceANewerOneBegan() {
        let blocker = DispatchSemaphore(value: 0)
        engine.slider.raiseQueue.async { blocker.wait() }
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        context.continuousEnded(device: 1, reason: .lifted)
        drainMain()
        XCTAssertTrue(context.beginContinuous(resting, device: 1))   // newer slide: lastID moved on
        blocker.signal()
        settle()
        XCTAssertTrue(list.raised.isEmpty)
        context.continuousEnded(device: 1, reason: .interrupted)
        settle()
    }
}
