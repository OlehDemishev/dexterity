import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// The keys of the app switcher, in memory (#90). Never a real key: it writes down what `AppSwitcherKeys` posted and
/// keeps the Command key's state as a keyboard would, so a test can say whether Command was left down. A post can be
/// held back (`block`), to play a poster that is stuck.
final class FakeSwitcherKeys: SwitcherKeyBackend, @unchecked Sendable {
    struct Entry {
        var event: SwitcherKeyEvent
        var onMain: Bool
        var queue: String
        /// Whether the marker file was there when the event was posted.
        var markerExisted: Bool
        /// The post was held back for a while inside the backend (a poster that is stuck).
        var stalled = false
    }

    /// A one-shot hold on the next post of an event: `entered` is signalled when the post arrives, and it goes on
    /// when `release` is signalled.
    struct Block {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var commandDown = false
    private var blocks: [SwitcherKeyEvent: Block] = [:]
    var markerURL: URL?
    var modifierHeld = false
    var secureInput = false
    /// Command reads as down before anything was posted: what a crashed run leaves.
    var commandDownAtStart = false
    var failing: Set<SwitcherKeyEvent> = []
    /// For a model test: how long each post takes inside the backend and whether it fails. Called with no lock held.
    var behavior: ((SwitcherKeyEvent) -> (delay: TimeInterval, fails: Bool))?
    /// Called with no lock held right after an event was recorded: `down` is Command's state then.
    var probe: ((SwitcherKeyEvent, _ down: Bool) -> Void)?
    private var stallsInFlight = 0
    /// Posts that are held back inside the backend now.
    var inFlightStalls: Int { lock.lock(); defer { lock.unlock() }; return stallsInFlight }

    var log: [Entry] { lock.lock(); defer { lock.unlock() }; return entries }
    var events: [SwitcherKeyEvent] { log.map(\.event) }
    var isDown: Bool { lock.lock(); defer { lock.unlock() }; return commandDown }

    @discardableResult
    func block(_ event: SwitcherKeyEvent) -> Block {
        let block = Block()
        lock.lock(); blocks[event] = block; lock.unlock()
        return block
    }

    func post(_ event: SwitcherKeyEvent) -> Bool {
        lock.lock()
        let held = blocks.removeValue(forKey: event)
        lock.unlock()
        if let held {
            held.entered.signal()
            held.release.wait()
        }
        let planned = behavior?(event)
        var stalled = false
        if let planned, planned.delay > 0 {
            stalled = planned.delay >= 0.015
            if stalled { lock.lock(); stallsInFlight += 1; lock.unlock() }
            Thread.sleep(forTimeInterval: planned.delay)
        }
        lock.lock()
        let queue = String(cString: __dispatch_queue_get_label(nil))
        let marker = markerURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        if stalled { stallsInFlight -= 1 }
        guard !failing.contains(event), planned?.fails != true else {
            lock.unlock()
            return false
        }
        entries.append(Entry(event: event, onMain: Thread.isMainThread, queue: queue, markerExisted: marker, stalled: stalled))
        if event == .commandDown { commandDown = true }
        if event == .commandUp { commandDown = false }
        let down = commandDown
        lock.unlock()
        probe?(event, down)
        return true
    }

    func commandIsDown() -> Bool { lock.lock(); defer { lock.unlock() }; return commandDown || commandDownAtStart }
    /// A modifier the user holds, or Command as this fake's own key reads on a real Mac while it is down.
    func userHoldsModifier() -> Bool { lock.lock(); defer { lock.unlock() }; return modifierHeld || commandDown }
    func secureInputIsOn() -> Bool { secureInput }

    /// What is wrong with this order of events, or nil: every Tab and Escape inside a hold, Escape at most once and
    /// only before the up, Command up last, and Command not left down.
    static func problem(in events: [SwitcherKeyEvent]) -> String? {
        var down = false
        var escaped = false
        for (index, event) in events.enumerated() {
            switch event {
            case .commandDown:
                if down { return "Command went down twice (event \(index))" }
                down = true
                escaped = false
            case .tab, .shiftTab:
                if !down || escaped { return "a Tab outside a hold (event \(index))" }
            case .escape:
                if !down || escaped { return "a stray Escape (event \(index))" }
                escaped = true
            case .commandUp:
                if !down { return "Command up while it was up (event \(index))" }
                down = false
                escaped = false
            }
        }
        return down ? "Command was left down" : nil
    }
}

/// Switching apps through the engine (#90, ADR-0044): macOS's own switcher driven by a Command key that is held for
/// the gesture, and that must never stay down. Fakes only: no real key is posted, no real window listed.
final class SwitchAppsEngineTests: XCTestCase {
    private static let fast = Slider.Timing(watchdogInterval: 3600, keyDelay: 0.001, keyStepSpacing: 0.0005,
                                            keyQuitTimeout: 0.3)

    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private var keys = FakeSwitcherKeys()
    private var clock = SliderClock()
    private let pointer = FakePointer()
    private let levels = FakeLevels()
    private let list = FakeWindowList()
    private var states: [WindowSwitchPanelState] = []

    private let lifting = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)
    private let resting = Trigger.trackpadSlide(fingers: 4, axis: .vertical)
    private let turning = Trigger.trackpadTurn(fingers: 3)
    private let windowsSlide = Trigger.trackpadSlide(fingers: 3, axis: .horizontal)
    private let commandQ = KeyCombo(key: "q", modifiers: [.cmd])

    private func makeHarness(timing: Slider.Timing = SwitchAppsEngineTests.fast, trusted: Bool = true,
                             haptics: HapticPlaying = NoHaptics()) -> EngineHarness {
        let clock = self.clock
        let harness = EngineHarness(accessibilityTrusted: trusted, levels: levels, pointer: pointer, windowList: list,
                                    sliderTiming: timing, monotonicNow: { clock.now }, haptics: haptics,
                                    switcherKeys: keys)
        keys.markerURL = harness.store.appSwitcherMarkerURL
        return harness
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
            Rule(name: "Apps", trigger: lifting, actions: [.switchWindows(style: .apps, pick: .lift)]),
            Rule(name: "Apps rest", trigger: resting, actions: [.switchWindows(style: .apps, pick: .rest)]),
            Rule(name: "Apps turn", trigger: turning, actions: [.switchWindows(style: .apps, pick: .lift)]),
            Rule(name: "Windows", trigger: windowsSlide, actions: [.switchWindows(style: .windows, pick: .lift)])
        ]
        for rule in rules { XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok) }
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func drainMain() {
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    /// Everything queued has run: keys posted, panel states delivered.
    private func settle() {
        engine.slider.waitForPointer()
        engine.slider.waitForLevels()
        XCTAssertTrue(engine.slider.keys.waitUntilQuiet(), "the worker has done what it was asked")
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

    private func assertValid(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(FakeSwitcherKeys.problem(in: keys.events), "\(message) \(keys.events)", file: file, line: line)
        XCTAssertFalse(keys.isDown, "\(message): Command is up", file: file, line: line)
    }

    private func typeCommandQ() -> Bool {
        context.fire(.keyboardShortcut(combo: commandQ), reportUnmatched: false)
    }

    // MARK: - Begin, steps, lift

    func testBeginPressesCommandAndTabAndEachStepIsOneTabOrShiftTabAndALiftPicks() {
        XCTAssertTrue(begin(lifting))
        // Tab opens the switcher on the next app: the fingers are on the app you were in, so one step back.
        XCTAssertEqual(keys.events, [.commandDown, .tab, .shiftTab])
        move(to: 0.125)
        XCTAssertEqual(keys.events.suffix(1), [.tab])
        move(to: 0.25)
        XCTAssertEqual(keys.events.suffix(1), [.tab])
        move(to: 0.2)
        XCTAssertEqual(keys.events.count, 5, "not yet a step back")
        move(to: 0.1)
        XCTAssertEqual(keys.events.suffix(1), [.shiftTab])
        move(to: 0.25)
        XCTAssertEqual(keys.events.suffix(1), [.tab])
        XCTAssertEqual(keys.events.filter { $0 == .commandUp }.count, 0, "nothing is picked while the fingers go on")
        lift()
        XCTAssertEqual(keys.events.suffix(2), [.tab, .commandUp], "a lift picks: Command up, no Escape")
        XCTAssertFalse(keys.events.contains(.escape))
        XCTAssertTrue(states.isEmpty, "Dexterity draws no panel: macOS shows its own")
        XCTAssertFalse(engine.slider.isSliding)
        assertValid()
    }

    func testNothingIsPostedOnTheInputThreadOrMain() {
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        lift()
        XCTAssertFalse(keys.log.isEmpty)
        for entry in keys.log {
            XCTAssertFalse(entry.onMain, "\(entry.event) on main")
            XCTAssertEqual(entry.queue, "app.dexterity.switcherkeys", "\(entry.event) on the posting queue")
        }
    }

    func testTheSelectionNeverGoesBelowTheAppYouWereIn() {
        XCTAssertTrue(begin(lifting))
        move(to: -1)
        XCTAssertEqual(keys.events, [.commandDown, .tab, .shiftTab], "nothing below position 0")
        move(to: 0.125)
        XCTAssertEqual(keys.events.suffix(1), [.tab], "back up from the clamp: one step from there, not from -1")
        lift()
        assertValid()
    }

    func testLiftingOnTheAppYouWereInCancelsAndSoDoesALiftThatCameBack() {
        XCTAssertTrue(begin(lifting))
        lift()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp], "nothing to switch to: nothing is picked")
        assertValid()

        keys = FakeSwitcherKeys()
        h.tearDown()
        h = makeHarness()
        start()
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        move(to: 0)
        lift()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
        assertValid()
    }

    func testRestPicksOnlyAfterTheSelectionStoodStill() {
        XCTAssertTrue(begin(resting))
        clock.advance(1)
        move(to: 0.25)
        clock.advance(0.299)
        lift()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp], "0.299 s: still moving, cancelled")
        assertValid()

        keys = FakeSwitcherKeys()
        h.tearDown()
        h = makeHarness()
        start()
        XCTAssertTrue(begin(resting))
        clock.advance(1)
        move(to: 0.25)
        clock.advance(0.3)
        lift()
        XCTAssertEqual(keys.events.suffix(1), [.commandUp])
        XCTAssertFalse(keys.events.contains(.escape), "0.3 s: rested, picked")
        assertValid()
    }

    func testStepsMadeWhileATabIsStuckAreCoalescedToTheirNetResult() {
        let stuck = keys.block(.tab)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        context.continuousChanged(device: 1, progress: 0.375)
        context.continuousChanged(device: 1, progress: 0.25)
        stuck.release.signal()
        settle()
        XCTAssertEqual(keys.events, [.commandDown, .tab, .tab], "three steps and one back: one Tab after the opening one")
        lift()
        assertValid()
    }

    func testAPickCatchesUpWithTheFingersBeforeCommandGoesUp() {
        let stuck = keys.block(.tab)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        context.continuousChanged(device: 1, progress: 0.375)
        context.continuousEnded(device: 1, reason: .lifted)
        stuck.release.signal()
        settle()
        XCTAssertEqual(keys.events, [.commandDown, .tab, .tab, .tab, .commandUp], "the switcher shows the third app when Command goes up")
        assertValid()
    }

    func testACancelBeforeTheFirstTabIsCommandUpAloneNoEscapeReachesTheApp() {
        let stuck = keys.block(.commandDown)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        context.continuousEnded(device: 1, reason: .lifted)   // on the app you were in: a cancel
        stuck.release.signal()
        settle()
        XCTAssertEqual(keys.events, [.commandDown, .commandUp], "the switcher was never opened: no Tab, and no Escape (⌘⎋) for the app")
        assertValid()
    }

    func testAQuickFlickThatPicksBeforeTheFirstTabStillOpensCatchesUpAndPicks() {
        let stuck = keys.block(.commandDown)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        context.continuousChanged(device: 1, progress: 0.25)
        context.continuousEnded(device: 1, reason: .lifted)
        stuck.release.signal()
        settle()
        XCTAssertEqual(keys.events, [.commandDown, .tab, .tab, .commandUp], "opened, caught up to the second app, picked")
        assertValid()
    }

    func testAPickThatCannotCatchUpCancelsInsteadOfPickingAWrongApp() {
        let stuck = keys.block(.tab)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        context.continuousChanged(device: 1, progress: 4)   // far more than one catch-up budget
        context.continuousEnded(device: 1, reason: .lifted)
        stuck.release.signal()
        settle()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp], "not caught up: nothing is picked")
        XCTAssertLessThanOrEqual(keys.events.filter { $0 == .tab }.count, 1 + AppSwitcherKeys.maxCatchUp)
        assertValid()
    }

    func testATabThatFailsMovesNoPositionAndAnOpeningTabThatFailsCancels() {
        keys.failing = [.tab]
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(keys.events, [.commandDown, .commandUp], "the switcher did not open: cancelled, no Escape")
        XCTAssertFalse(engine.slider.isSliding)
        assertValid()
    }

    func testASecondSlideAfterAReleaseWorks() {
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        lift()
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        lift()
        XCTAssertEqual(keys.events.filter { $0 == .commandDown }.count, 2)
        XCTAssertEqual(keys.events.filter { $0 == .commandUp }.count, 2)
        assertValid()
        XCTAssertTrue(begin(turning))
        context.continuousEnded(device: 1)
        settle()
        assertValid()
    }

    func testTheWindowStyleAndLevelSlidesNeverTouchTheKeys() {
        XCTAssertTrue(begin(windowsSlide))
        move(to: 0.25)
        lift()
        XCTAssertTrue(keys.events.isEmpty)
        XCTAssertFalse(keys.commandIsDown())
        XCTAssertFalse(engine.slider.keys.markerExists)
    }

    // MARK: - The marker

    func testTheMarkerIsThereBeforeCommandGoesDownAndGoneAfterItIsUp() {
        XCTAssertFalse(engine.slider.keys.markerExists)
        XCTAssertTrue(begin(lifting))
        XCTAssertTrue(engine.slider.keys.markerExists, "while Command is held")
        move(to: 0.125)
        lift()
        let log = keys.log
        XCTAssertTrue(log.first?.event == .commandDown && log.first?.markerExisted == true, "written before Command goes down")
        XCTAssertTrue(log.last?.event == .commandUp && log.last?.markerExisted == true, "still there when Command goes up")
        XCTAssertFalse(engine.slider.keys.markerExists, "removed after it is up")
    }

    func testAMarkerThatCannotBeWrittenMeansNothingIsPressed() {
        // A folder where the file should go: the write fails.
        try? FileManager.default.createDirectory(at: h.store.appSwitcherMarkerURL, withIntermediateDirectories: true)
        XCTAssertTrue(begin(lifting), "the slide begins; it presses nothing")
        XCTAssertEqual(states.last, .cannotSwitchApps(.cannotProtect, axis: .horizontal))
        XCTAssertFalse(typeCommandQ(), "no Command is held: the key goes on")
        move(to: 0.5)
        lift()
        XCTAssertTrue(keys.events.isEmpty)
        XCTAssertEqual(states.last, .closed)
        try? FileManager.default.removeItem(at: h.store.appSwitcherMarkerURL)
        XCTAssertTrue(begin(lifting))
        lift()
        XCTAssertFalse(keys.events.isEmpty, "the next one works")
        assertValid()
    }

    private func makeKeys(root: URL, fake: FakeSwitcherKeys) -> AppSwitcherKeys {
        AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("marker.json"), isAccessibilityTrusted: { true },
                        timing: Self.fast)
    }

    func testAMarkerFoundAtStartWithCommandStillDownLetsGoOfItWithEscapeFirst() throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeSwitcherKeys()
        fake.markerURL = root.appendingPathComponent("marker.json")
        fake.commandDownAtStart = true
        let leftovers = makeKeys(root: root, fake: fake)
        try Data("{}".utf8).write(to: fake.markerURL!)
        leftovers.clearLeftovers()
        XCTAssertTrue(leftovers.waitUntilIdle())
        XCTAssertEqual(fake.events, [.escape, .commandUp])
        XCTAssertFalse(leftovers.markerExists)
    }

    func testAMarkerFoundAtStartWithCommandUpOnlyRemovesTheMarker() throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeSwitcherKeys()
        let leftovers = makeKeys(root: root, fake: fake)
        try Data("{}".utf8).write(to: root.appendingPathComponent("marker.json"))
        leftovers.clearLeftovers()
        XCTAssertTrue(leftovers.waitUntilIdle())
        XCTAssertTrue(fake.events.isEmpty, "a stray Escape must not reach the user's app")
        XCTAssertFalse(leftovers.markerExists)
    }

    func testWithoutAMarkerNothingIsPostedAtStartWhateverCommandReads() {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeSwitcherKeys()
        fake.commandDownAtStart = true   // the user's own finger
        let leftovers = makeKeys(root: root, fake: fake)
        leftovers.clearLeftovers()
        XCTAssertTrue(leftovers.waitUntilIdle())
        XCTAssertTrue(fake.events.isEmpty)
    }

    func testTypedKeysAreNotSwallowedWhileStartLooksForAMarkerThatIsNotThere() {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let looking = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        let leftovers = AppSwitcherKeys(backend: FakeSwitcherKeys(), markerURL: root.appendingPathComponent("marker.json"),
                                        isAccessibilityTrusted: { true }, fileExists: { _ in
            looking.signal()
            _ = answer.wait(timeout: .now() + 5)
            return false
        })
        leftovers.clearLeftovers()
        XCTAssertEqual(looking.wait(timeout: .now() + 5), .success)
        XCTAssertFalse(leftovers.isHolding)
        answer.signal()
        XCTAssertTrue(leftovers.waitUntilIdle())
    }

    func testAMarkerStaysWhenTheLeftoverCouldNotBeLetGoOf() throws {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeSwitcherKeys()
        fake.commandDownAtStart = true
        fake.failing = [.commandUp]
        let leftovers = makeKeys(root: root, fake: fake)
        try Data("{}".utf8).write(to: root.appendingPathComponent("marker.json"))
        leftovers.clearLeftovers()
        XCTAssertTrue(leftovers.waitUntilIdle())
        XCTAssertTrue(leftovers.markerExists, "tried again at the next start")
    }

    func testTheEngineLetsGoOfALeftoverCommandAtStart() throws {
        h.tearDown()
        keys = FakeSwitcherKeys()
        keys.commandDownAtStart = true
        h = makeHarness()
        try Data("{}".utf8).write(to: h.store.appSwitcherMarkerURL)
        engine.start()
        XCTAssertTrue(engine.slider.keys.waitUntilIdle())
        XCTAssertEqual(keys.events, [.escape, .commandUp])
        XCTAssertFalse(engine.slider.keys.markerExists)
    }

    // MARK: - Refusals press nothing

    func testEveryRefusalPressesNothingAndSaysWhy() {
        let scenarios: [(String, AppSwitchRefusal, () -> Void, () -> Void)] = [
            ("a modifier is held", .modifierHeld, { self.keys.modifierHeld = true }, { self.keys.modifierHeld = false }),
            ("Secure Input is on", .secureInput, { self.keys.secureInput = true }, { self.keys.secureInput = false }),
            ("Accessibility is missing", .accessibility, { self.h.permissions.trusted = false }, { self.h.permissions.trusted = true }),
            ("the key tap is off", .keyTapOff, { self.h.keyboard.tapActive = false }, { self.h.keyboard.tapActive = true })
        ]
        for (name, reason, refuse, allow) in scenarios {
            states = []
            refuse()
            XCTAssertTrue(begin(lifting), "\(name): the slide begins")
            XCTAssertEqual(states, [.cannotSwitchApps(reason, axis: .horizontal)], name)
            XCTAssertFalse(typeCommandQ(), "\(name): no Command is held, so the key goes on")
            move(to: 0.5)
            lift()
            XCTAssertTrue(keys.events.isEmpty, "\(name): nothing was pressed")
            XCTAssertEqual(states.last, .closed, name)
            XCTAssertFalse(engine.slider.keys.markerExists, name)
            XCTAssertFalse(engine.slider.isSliding, name)
            allow()
            XCTAssertTrue(begin(lifting), name)
            XCTAssertFalse(keys.events.isEmpty, "\(name): works again")
            lift()
            assertValid(name)
            keys = FakeSwitcherKeys()
            h.tearDown()
            h = makeHarness()
            start()
        }
    }

    // MARK: - The user's own keys

    func testAKeyTypedWhileCommandIsHeldCancelsAndIsSwallowedBeforeAnyRule() {
        // A rule on that very key: it must not run while Command is held.
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "Hide", trigger: .keyboardShortcut(combo: commandQ),
                                                              actions: [.hideFrontApp])), from: .ui), .ok)
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        XCTAssertTrue(typeCommandQ(), "Command-Q would quit the app in front: swallowed, though a rule is bound to it")
        settle()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
        XCTAssertFalse(engine.slider.isSliding)
        XCTAssertTrue(h.handler.performed.isEmpty, "the rule on that key did not run")
        XCTAssertTrue(typeCommandQ(), "Command is up: the key is the app's again, and its rule runs")
        let deadline = Date().addingTimeInterval(5)
        while h.handler.performed.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(h.handler.performed, [.hideFrontApp])
        assertValid()
    }

    func testEscapeAndAnyOtherKeyAreSwallowedOnceWhileHeld() {
        for key in [KeyCombo(key: "escape", modifiers: []), KeyCombo(key: "h", modifiers: [.cmd]), KeyCombo(key: "a", modifiers: [])] {
            keys = FakeSwitcherKeys()
            h.tearDown()
            h = makeHarness()
            start()
            XCTAssertTrue(begin(lifting))
            XCTAssertTrue(context.fire(.keyboardShortcut(combo: key), reportUnmatched: false), "\(key)")
            settle()
            XCTAssertEqual(keys.events.filter { $0 == .escape }.count, 1, "\(key): one Escape of ours")
            assertValid()
            XCTAssertFalse(context.fire(.keyboardShortcut(combo: key), reportUnmatched: false), "\(key): once")
        }
    }

    func testKeysPassWhileWindowsAreSwitchedOrNothingIsHeld() {
        XCTAssertFalse(typeCommandQ())
        XCTAssertTrue(begin(windowsSlide))
        XCTAssertFalse(typeCommandQ(), "windows hold no key")
        lift()
        XCTAssertFalse(typeCommandQ())
    }

    // MARK: - Every end releases once

    /// Each end begins its own slide, moves to the third app, ends it its way and checks: one Escape, then Command
    /// up, last, and nothing after; Command up; the marker gone; the slide over; a lift after it posts nothing.
    func testEveryEndThatIsNotALiftCancelsOnceWithEscapeThenCommandUp() {
        let ends: [(String, () -> Void)] = [
            ("a finger landed or replaced", { self.context.continuousEnded(device: 1, reason: .interrupted) }),
            ("device gone, reset or reconfiguration", { self.context.continuousEnded(device: 1) }),
            ("pause", { XCTAssertEqual(self.engine.execute(.setPaused(paused: true), from: .ui), .ok) }),
            ("rules reloaded", { XCTAssertEqual(self.engine.execute(.reloadConfig, from: .ui), .ok) }),
            ("rules changed", {
                XCTAssertEqual(self.engine.execute(.upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])), from: .ui), .ok)
            }),
            ("trackpad module stopped", {
                XCTAssertEqual(self.engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
            }),
            ("keyboard module stopped", {
                XCTAssertEqual(self.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
            }),
            ("system sleep", { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil) }),
            ("display sleep", { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil) }),
            ("session switch", { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil) }),
            ("quit", { self.engine.stop() }),
            ("slider watchdog", {
                self.clock.advance(0.6)
                self.engine.slider.pointerQueue.sync { self.engine.slider.checkWatchdog() }
            }),
            ("keys watchdog", {
                self.clock.advance(0.6)
                self.engine.slider.keys.checkWatchdog()
            }),
            ("slider watchdog, too long", {
                // A slide that lasts longer than a minute, with frames all the way.
                self.clock.advance(0.4)
                self.context.continuousChanged(device: 1, progress: 0.26)
                for _ in 0..<150 {
                    self.clock.advance(0.4)
                    self.context.continuousChanged(device: 1, progress: 0.25)
                }
                self.engine.slider.pointerQueue.sync { self.engine.slider.checkWatchdog() }
            }),
            ("keys watchdog, too long", {
                for _ in 0..<160 {
                    self.clock.advance(0.4)
                    self.context.continuousChanged(device: 1, progress: 0.25)
                }
                self.engine.slider.keys.checkWatchdog()
            }),
            ("a key typed", { XCTAssertTrue(self.typeCommandQ()) }),
            ("Escape typed", { XCTAssertTrue(self.context.fire(.keyboardShortcut(combo: KeyCombo(key: "escape", modifiers: [])), reportUnmatched: false)) })
        ]
        for (name, end) in ends {
            h.tearDown()
            clock = SliderClock()
            keys = FakeSwitcherKeys()
            h = makeHarness()
            start()
            XCTAssertTrue(begin(lifting), name)
            move(to: 0.25)
            end()
            settle()
            let events = keys.events
            XCTAssertEqual(events.filter { $0 == .commandDown }.count, 1, "\(name) \(events)")
            XCTAssertEqual(events.filter { $0 == .escape }.count, 1, "\(name): exactly one Escape \(events)")
            XCTAssertEqual(events.filter { $0 == .commandUp }.count, 1, "\(name): exactly one Command up \(events)")
            XCTAssertEqual(events.suffix(2), [.escape, .commandUp], "\(name): Escape, then up, up last \(events)")
            assertValid(name)
            XCTAssertFalse(engine.slider.isSliding, name)
            XCTAssertFalse(engine.slider.keys.markerExists, name)
            XCTAssertFalse(engine.slider.keys.isHolding, name)
            // The fingers lift afterwards, or go on moving: still nothing.
            context.continuousChanged(device: 1, progress: 0.5)
            context.continuousEnded(device: 1, reason: .lifted)
            settle()
            XCTAssertEqual(keys.events, events, "\(name): nothing more is posted")
        }
    }

    func testAnEndRightAfterTheBeginReleasesToo() {
        // No settle in between: the end is queued behind the begin.
        for _ in 0..<20 {
            keys = FakeSwitcherKeys()
            h.tearDown()
            h = makeHarness()
            start()
            XCTAssertTrue(context.beginContinuous(lifting, device: 1))
            XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
            settle()
            assertValid()
        }
    }

    // MARK: - Quit

    func testQuitLetsGoOfCommandBeforeItGoesOn() {
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        let before = Date()
        engine.stop()
        XCTAssertLessThan(Date().timeIntervalSince(before), 2)
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
        assertValid()
        XCTAssertFalse(engine.slider.begin(target: .apps(pick: .lift, axis: .horizontal), device: 1, holdsPointer: false), "nothing begins after Quit")
        XCTAssertFalse(engine.slider.keys.begin(token: 99), "nor in the keys")
        _ = engine.slider.keys.waitUntilIdle()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
    }

    func testQuitWithAStuckBackendPostsOneUpFromItsOwnThreadAndTheWorkerEndsWithItsOwn() {
        let stuck = keys.block(.tab)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        let before = Date()
        engine.stop()
        XCTAssertLessThan(Date().timeIntervalSince(before), 3, "Quit gave up on the stuck worker")
        XCTAssertFalse(keys.isDown, "Command was let go from Quit's own thread")
        XCTAssertEqual(keys.events, [.commandDown, .commandUp])
        XCTAssertTrue(engine.slider.keys.markerExists, "the marker stays until the worker has let go itself")
        stuck.release.signal()
        _ = engine.slider.keys.waitUntilIdle()
        XCTAssertEqual(keys.events, [.commandDown, .commandUp, .tab, .commandUp],
                       "the Tab that was already out, then the worker's own Command up and no Escape")
        XCTAssertFalse(engine.slider.keys.markerExists, "the worker's Command up worked, so the marker is gone")
    }

    // MARK: - The watchdog

    func testTheKeysOwnWatchdogReleasesWithMainBlockedAndTheTimerRunning() {
        // Real clock and a real timer; this thread (main) just waits and runs nothing.
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let timing = Slider.Timing(frameTimeout: 0.15, maxDuration: 60, watchdogInterval: 0.02, keyDelay: 0.001, keyStepSpacing: 0.0005)
        let owner = AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m.json"), isAccessibilityTrusted: { true },
                                    timing: timing)
        let stopped = Atomic<UInt64?>(nil)
        owner.onStopped = { stopped.set($0) }
        XCTAssertTrue(owner.begin(token: 7))
        let deadline = Date().addingTimeInterval(10)
        while fake.events.last != .commandUp, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(fake.events.suffix(2), [.escape, .commandUp], "no frame: released by the timer")
        XCTAssertFalse(fake.isDown)
        while stopped.value == nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertEqual(stopped.value, 7, "the slider is told")
        XCTAssertTrue(fake.log.allSatisfy { !$0.onMain })
        XCTAssertFalse(owner.markerExists)
        _ = owner.waitUntilIdle()
        XCTAssertNil(FakeSwitcherKeys.problem(in: fake.events), "\(fake.events)")
    }

    func testASlowBackendStillEndsRight() {
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        fake.markerURL = root.appendingPathComponent("m.json")
        fake.behavior = { _ in (Double.random(in: 0.02...0.1), false) }
        let owner = AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m.json"), isAccessibilityTrusted: { true },
                                    timing: Slider.Timing(frameTimeout: 5, maxDuration: 60, watchdogInterval: 0.02, keyDelay: 0.001, keyStepSpacing: 0.0005))
        XCTAssertTrue(owner.begin(token: 1))
        owner.frame(token: 1, position: 3)
        XCTAssertTrue(owner.waitUntilQuiet())
        owner.finish(token: 1, pick: true)
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertEqual(fake.events, [.commandDown, .tab, .tab, .tab, .commandUp], "caught up to where the fingers are, picked")
        XCTAssertFalse(owner.markerExists)
        XCTAssertFalse(owner.isHolding)
    }

    func testACommandUpThatFailsAtFirstIsTriedAgainAndThenWorks() {
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        fake.markerURL = root.appendingPathComponent("m.json")
        let tries = Atomic(0)
        fake.behavior = { event in
            guard event == .commandUp else { return (0, false) }
            tries.set(tries.value + 1)
            return (0, tries.value < 3)
        }
        let owner = AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m.json"), isAccessibilityTrusted: { true },
                                    timing: Slider.Timing(frameTimeout: 5, maxDuration: 60, watchdogInterval: 0.01, keyDelay: 0.001, keyStepSpacing: 0.0005))
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        owner.finish(token: 1, pick: false)
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertFalse(fake.isDown)
        XCTAssertGreaterThanOrEqual(tries.value, 3)
        XCTAssertFalse(owner.markerExists, "removed after the successful up")
    }

    func testACommandUpThatNeverWorksKeepsTheMarkerAndGivesTheKeyboardBackAfterTwoSeconds() {
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        fake.markerURL = root.appendingPathComponent("m.json")
        fake.failing = [.commandUp]
        let owner = AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m.json"), isAccessibilityTrusted: { true },
                                    timing: Slider.Timing(frameTimeout: 5, maxDuration: 60, watchdogInterval: 0.01, keyDelay: 0.001, keyStepSpacing: 0.0005))
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        let ended = Date()
        owner.finish(token: 1, pick: false)
        XCTAssertTrue(owner.isHolding, "typed keys are swallowed while the release is tried")
        Thread.sleep(forTimeInterval: AppSwitcherKeys.holdingBound + 0.15)
        XCTAssertFalse(owner.isHolding, "never longer than the bound: the keyboard is the user's again")
        XCTAssertGreaterThan(Date().timeIntervalSince(ended), AppSwitcherKeys.holdingBound)
        XCTAssertTrue(owner.waitUntilIdle(timeout: 5), "the worker gives up too")
        XCTAssertTrue(owner.markerExists, "never released: the next start checks")
        XCTAssertTrue(fake.isDown, "Command is still down: only the next start can let go of it")
        fake.failing = []
        owner.clearLeftovers()
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertFalse(fake.isDown, "the next start let go of it")
        XCTAssertFalse(owner.markerExists)
        XCTAssertTrue(owner.begin(token: 2), "and a new slide can begin")
        XCTAssertTrue(owner.waitUntilQuiet())
        owner.finish(token: 2, pick: false)
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertFalse(fake.isDown)
        XCTAssertFalse(owner.markerExists)
    }

    func testSecureInputComingOnDuringTheHoldReleasesIt() {
        XCTAssertTrue(begin(lifting))
        move(to: 0.125)
        keys.secureInput = true
        engine.slider.keys.checkWatchdog()
        settle()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
        XCTAssertFalse(engine.slider.isSliding)
        assertValid()
    }

    func testAFrameKeepsTheHoldAliveAndAnOldOneDoesNot() {
        XCTAssertTrue(begin(lifting))
        for _ in 0..<5 {
            clock.advance(0.4)
            context.continuousChanged(device: 1, progress: 0.01)
            engine.slider.keys.checkWatchdog()
        }
        settle()
        XCTAssertFalse(keys.events.contains(.escape), "frames every 0.4 s keep it alive")
        clock.advance(0.6)
        engine.slider.keys.checkWatchdog()
        settle()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
    }

    // MARK: - Races

    func testBeginRacingWithEndAllAndCloseNeverLeavesCommandDown() {
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for round in 0..<300 {
            let fake = FakeSwitcherKeys()
            let owner = AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m\(round).json"),
                                        isAccessibilityTrusted: { true }, timing: Self.fast)
            let slider = Slider(pointer: FakePointer(), levels: FakeLevels(), timing: Self.fast, keys: owner)
            let group = DispatchGroup()
            let go = DispatchSemaphore(value: 0)
            DispatchQueue.global().async(group: group) {
                go.wait()
                _ = slider.begin(target: .apps(pick: .lift, axis: .horizontal), device: 1, holdsPointer: false)
                slider.changed(device: 1, progress: 0.25)
                slider.changed(device: 1, progress: 0.5)
            }
            DispatchQueue.global().async(group: group) {
                go.wait()
                usleep(UInt32.random(in: 0..<400))
                switch round % 3 {
                case 0: slider.endAll()
                case 1: slider.close()
                default: slider.end(device: 1, reason: .lifted)
                }
            }
            go.signal()
            go.signal()
            group.wait()
            // Whatever came first, a slide that is still under way ends now.
            slider.endAll()
            slider.close()
            XCTAssertTrue(owner.waitUntilIdle(), "round \(round)")
            XCTAssertNil(FakeSwitcherKeys.problem(in: fake.events), "round \(round): \(fake.events)")
            XCTAssertFalse(fake.isDown, "round \(round)")
            XCTAssertFalse(owner.isHolding, "round \(round)")
            XCTAssertFalse(owner.markerExists, "round \(round)")
        }
    }

    func testABeginAfterCloseIsRefusedAndPressesNothing() {
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = makeKeys(root: root, fake: fake)
        let slider = Slider(pointer: FakePointer(), levels: FakeLevels(), timing: Self.fast, keys: owner)
        slider.close()
        XCTAssertFalse(slider.begin(target: .apps(pick: .lift, axis: .horizontal), device: 1, holdsPointer: false))
        XCTAssertFalse(owner.begin(token: 5))
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertTrue(fake.events.isEmpty)
    }

    func testAFailedCommandDownIsNotLeftHeldAndSaysWhy() {
        keys.failing = [.commandDown]
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(states.last, .cannotSwitchApps(.cannotProtect, axis: .horizontal))
        XCTAssertTrue(keys.events.isEmpty, "nothing went down, so no Command up either: \(keys.events)")
        XCTAssertFalse(engine.slider.keys.isHolding)
        XCTAssertFalse(engine.slider.keys.markerExists)
        lift()
        XCTAssertTrue(keys.events.isEmpty, "no Tab without Command")
    }

    // MARK: - The rest of the gesture's machinery

    func testAStepIsATapOfTheTrackpadLikeAWindowStep() {
        h.tearDown()
        let haptics = FakeHaptics()
        h = makeHarness(haptics: haptics)
        start()
        var gestures = engine.settings.gestures
        gestures.haptics = .rulesAndSteps
        XCTAssertEqual(engine.execute(.updateGestureSettings(settings: gestures), from: .ui), .ok)
        XCTAssertTrue(begin(lifting))
        XCTAssertEqual(haptics.count, 1, "the start")
        move(to: 0.125)
        XCTAssertEqual(haptics.count, 2, "another app")
        move(to: 0.126)
        XCTAssertEqual(haptics.count, 2, "no step, no tap")
        move(to: -2)
        move(to: -3)
        XCTAssertEqual(haptics.count, 3, "back to the app you were in is a step; below it is none")
        lift()
    }

    func testTheVisualizerLearnsThatItSwitchesButNotWhich() {
        let fired = context.beginContinuousExplained(lifting, device: 1)
        XCTAssertTrue(fired.accepted)
        XCTAssertTrue(fired.switchesWindows)
        context.continuousEnded(device: 1)
        settle()
        assertValid()
    }

    // MARK: - A key the user typed is private

    func testNothingAboutASwallowedKeyIsLoggedStoredOrShown() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        var checked = 0
        for file in ["DexterityEngine/Input/AppSwitcherKeys.swift", "DexterityEngine/Actions/Slider.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("dexLog(") || line.contains("NSLog(") {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                checked += 1
                for word in ["combo", "KeyCombo", "keyCode", "key:", "typed"] {
                    XCTAssertFalse(line.contains(word), "\(file): \(line)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 1, "the scan sees the log lines")
        XCTAssertTrue(begin(lifting))
        move(to: 0.25)
        let before = engine.status.lastEvent
        XCTAssertTrue(typeCommandQ())
        settle()
        XCTAssertEqual(engine.status.lastEvent, before, "the key is not shown as an event")
        XCTAssertFalse("\(engine.status)".contains("\"q\""))
    }
}
