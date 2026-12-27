import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// The tap of the lock for the trackpad and mouse, made of nothing: events are handed to it on the input thread.
private final class FakeCleaningPointerTap: CleaningPointerTapping {
    var onEvent: ((CleaningPointerEvent) -> Bool)?
    var onDisabled: (() -> Void)?
    var canStart = true
    private(set) var isRunning = false
    private(set) var starts = 0

    func start(on runLoop: CFRunLoop) -> Bool {
        starts += 1
        isRunning = canStart
        return canStart
    }

    func stop() { isRunning = false }
}

/// The cleaning lock through the real key tap (installing nothing), the keyboard module and the engine (#112, ADR-0060), on a
/// clock of the test's. Events are made, handed to the tap's callback and never posted. Key codes: 0 A, 7 X, 12 Q, 55 and 54
/// the left and right ⌘.
final class CleaningLockEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var tap: KeyEventTap!
    private var pointer: FakeCleaningPointerTap!
    private var poster = FakeKeyPoster()
    private var replaced = FakeKeyPoster()
    private let secure = Atomic(false)
    private let clock = Atomic<TimeInterval>(1000)
    private var module: KeyboardModule!
    private var screens: [CleaningScreenState] = []
    private var lockedWhenShown: [Bool] = []
    private var canShow = true
    private var huds: [String] = []

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(recognizers: [any KeyRecognizer] = []) {
        let secure = self.secure, replaced = self.replaced, clock = self.clock
        tap = KeyEventTap(installs: false)
        tap.replacementPoster = { _, events in replaced.post(events) }
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster, secureInputIsOn: { secure.value },
                                recognizers: { _ in recognizers })
        pointer = FakeCleaningPointerTap()
        h = EngineHarness(keyboardModule: module, monotonicNow: { clock.value }, secureInput: { secure.value },
                          cleaningPointer: pointer, cleaningWatchInterval: 0.01)
        h.engine.onCleaningScreen = { [unowned self] state in
            screens.append(state)
            if case .open = state { lockedWhenShown.append(h.engine.cleaning.isLocked) }
            return canShow
        }
        h.engine.onShowHUD = { [unowned self] in huds.append($0) }
        h.engine.start()
        h.engine.frontApp.bundleID.set("test.front")
        for old in h.engine.ruleFile.rules { _ = h.engine.execute(.deleteRule(id: old.id), from: .ui) }
    }

    private var isLocked: Bool { h.engine.cleaning.isLocked }

    private func lock(_ settings: CleaningLockSettings? = nil, file: StaticString = #filePath, line: UInt = #line) {
        if let settings { XCTAssertEqual(h.engine.execute(.saveCleaningLock(settings: settings), from: .ui), .ok, file: file, line: line) }
        XCTAssertEqual(h.engine.execute(.startCleaningLock, from: .ui), .ok, file: file, line: line)
        XCTAssertTrue(isLocked, file: file, line: line)
    }

    private func advance(_ seconds: TimeInterval) { clock.set(clock.value + seconds) }

    private func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        h.engine.inputThread.performSync {}
    }

    /// The flags the event left the tap with; nil: swallowed.
    @discardableResult
    private func event(_ code: UInt16, _ type: CGEventType, _ flags: CGEventFlags = [], repeated: Bool = false,
                       marker: Int64? = nil) -> CGEventFlags? {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: type != .keyUp)!
        event.type = type
        event.flags = flags
        if repeated { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        if let marker { event.setIntegerValueField(.eventSourceUserData, value: marker) }
        return h.engine.inputThread.performSync { [tap] in
            tap!.handle(type: type, event: event) == nil ? nil : event.flags
        }
    }

    /// True: the tap let the key through.
    private func down(_ code: UInt16, repeated: Bool = false) -> Bool { event(code, .keyDown, repeated: repeated) != nil }
    private func up(_ code: UInt16) -> Bool { event(code, .keyUp) != nil }

    private let leftCommand = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x8)
    private let bothCommands = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x18)

    private func click(_ pointerEvent: CleaningPointerEvent) -> Bool {
        h.engine.inputThread.performSync { [pointer] in pointer!.onEvent?(pointerEvent) == true }
    }

    // MARK: - Starting

    func testOffTheTapListensAndDoesExactlyAsBefore() {
        start()
        XCTAssertNil(tap.cleaning)
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: false))
        XCTAssertTrue(down(0))
        XCTAssertTrue(up(0))
        XCTAssertEqual(pointer.starts, 0)
        XCTAssertNil(h.store.loadModuleSettings(id: "keyboard").options[CleaningLockSettings.optionKey])
    }

    func testTheWindowsAreThereBeforeTheLockAndKeysDoNothing() {
        start()
        lock()
        XCTAssertEqual(screens, [.open(CleaningScreenInfo(screen: .black, locksPointer: false, duration: 120))])
        XCTAssertEqual(lockedWhenShown, [false])
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: true))
        XCTAssertFalse(down(0))
        XCTAssertFalse(down(0, repeated: true))
        XCTAssertFalse(up(0))
        XCTAssertNil(event(55, .flagsChanged, leftCommand))
        XCTAssertNil(event(55, .flagsChanged, []))
        XCTAssertNotNil(event(0, .keyDown, marker: syntheticEventMarker), "Dexterity's own ups must get through")
        XCTAssertEqual(pointer.starts, 0, "the trackpad and mouse are not locked")
        XCTAssertNotNil(h.engine.status.paused)
        XCTAssertFalse(h.engine.status.paused, "never the user's Pause")
        // Asked again while it runs: nothing new.
        XCTAssertEqual(h.engine.execute(.startCleaningLock, from: .ui), .ok)
        XCTAssertEqual(screens.count, 1)
    }

    func testAKeyDownBeforeComesUpAndASwallowedKeysUpIsSwallowedAfterTheEnd() {
        start()
        XCTAssertTrue(down(7))
        lock()
        XCTAssertFalse(down(0))
        XCTAssertTrue(up(7))
        XCTAssertEqual(h.engine.execute(.endCleaningLock, from: .ui), .ok)
        pump()
        XCTAssertNotNil(tap.cleaning, "a release is still owed")
        XCTAssertTrue(down(12))
        XCTAssertFalse(up(0))
        pump()
        XCTAssertNil(tap.cleaning)
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: false))
        XCTAssertTrue(up(12))
    }

    func testATrackpadAndMouseLockSwallowsClicksAndScrollingAndGoesWithIt() {
        start()
        lock(CleaningLockSettings(locksPointer: true))
        XCTAssertTrue(pointer.isRunning)
        XCTAssertEqual(screens.last, .open(CleaningScreenInfo(screen: .black, locksPointer: true, duration: 120)))
        XCTAssertFalse(click(.up(1)), "a button down before the lock comes up")
        XCTAssertTrue(click(.down(0)))
        XCTAssertTrue(click(.dragged(0)))
        XCTAssertTrue(click(.scrolled))
        XCTAssertTrue(click(.up(0)))
        advance(121)
        XCTAssertFalse(click(.down(0)), "past the deadline the click goes on")
        pump()
        XCTAssertFalse(pointer.isRunning)
    }

    func testItDoesNotStartWhereItCouldNotBeSafe() {
        start()
        func refused(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
            guard case .failed(let message) = h.engine.execute(.startCleaningLock, from: .ui) else {
                return XCTFail("\(what) did not refuse", file: file, line: line)
            }
            XCTAssertEqual(huds.last, message, "\(what): the user is told", file: file, line: line)
            XCTAssertFalse(isLocked, file: file, line: line)
            XCTAssertNil(tap.cleaning, file: file, line: line)
            XCTAssertTrue(down(0), file: file, line: line)
            XCTAssertTrue(up(0), file: file, line: line)
        }
        secure.set(true)
        refused("Secure Input")
        secure.set(false)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        refused("Pause")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        canShow = false
        refused("no windows")
        XCTAssertEqual(screens.last, .closed)
        canShow = true
        h.engine.onCleaningScreen = nil
        refused("no handler")
        h.engine.onCleaningScreen = { _ in true }
        XCTAssertEqual(h.engine.execute(.saveCleaningLock(settings: CleaningLockSettings(locksPointer: true)), from: .ui), .ok)
        pointer.canStart = false
        refused("no pointer tap")
        XCTAssertEqual(h.engine.execute(.saveCleaningLock(settings: CleaningLockSettings()), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        guard case .failed = h.engine.execute(.startCleaningLock, from: .ui) else { return XCTFail("no key tap") }
        XCTAssertFalse(isLocked)
    }

    // MARK: - Rules

    func testNoRuleRunsWhileItLastsAndARuleCanStartIt() {
        start()
        let five = Trigger.trackpadTap(fingers: 5), four = Trigger.trackpadTap(fingers: 4)
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: Rule(name: "Clean", trigger: five, actions: [.lockForCleaning])), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: Rule(name: "Hide", trigger: four, actions: [.hideFrontApp])), from: .ui), .ok)
        for transport in [Transport.cli, .url, .http, .mcp] {
            guard case .denied = h.engine.execute(.runRule(name: "Clean"), from: transport, confirmed: true) else {
                return XCTFail("\(transport) started the lock by a rule's name")
            }
            guard case .denied = h.engine.execute(.startCleaningLock, from: transport, confirmed: true) else {
                return XCTFail("\(transport) started the lock")
            }
        }
        XCTAssertFalse(isLocked)
        let drops = h.trackpad.dropWaitingTapsCount
        XCTAssertEqual(h.trackpad.context?.fire(five), true)
        h.drainActions()
        XCTAssertTrue(isLocked)
        XCTAssertGreaterThan(h.trackpad.dropWaitingTapsCount, drops, "what was under way is dropped")
        XCTAssertEqual(h.trackpad.context?.fire(four), false)
        XCTAssertEqual(h.trackpad.context?.mayWaitForDoubleTap(.trackpadDoubleTap(fingers: 2)), false)
        h.drainActions()
        XCTAssertEqual(h.handler.performed, [])
        guard case .failed = h.engine.execute(.startTriggerRecording, from: .ui) else { return XCTFail("recording while locked") }
        XCTAssertEqual(h.engine.execute(.endCleaningLock, from: .ui), .ok)
        XCTAssertEqual(h.trackpad.context?.fire(four), true)
        h.drainActions()
        XCTAssertEqual(h.handler.performed, [.hideFrontApp])
    }

    // MARK: - What is under way ends

    func testAModifierTheKeyEngineHoldsIsLetGo() {
        start(recognizers: [KeyTest.TapOrHold()])
        XCTAssertFalse(down(KeyTest.tapKey))
        XCTAssertFalse(down(0), "replaced: ⌘ and the key")
        XCTAssertEqual(module.heldKeyCount, 1)
        lock()
        XCTAssertEqual(module.heldKeyCount, 0)
        XCTAssertTrue(poster.codes.contains("55u"), "\(poster.codes)")
    }

    func testAShortcutBeingHeldForTheProtectionIsForgotten() {
        start()
        XCTAssertEqual(h.engine.execute(.saveQuitProtection(settings: QuitProtectionSettings(quit: .hold, holdTime: 0.3)), from: .ui), .ok)
        h.engine.frontApp.bundleID.set("test.front")
        XCTAssertNil(event(12, .keyDown, .maskCommand))
        lock()
        pump(0.5)
        XCTAssertEqual(poster.codes, [], "⌘Q is not sent")
    }

    func testTheSnippetsPanelIsClosed() {
        start()
        var states: [SnippetMenuState] = []
        h.engine.onSnippetMenu = { states.append($0) }
        XCTAssertEqual(h.engine.execute(.runActions(actions: [.showSnippets]), from: .ui), .ok)
        h.drainActions()
        XCTAssertEqual(states.count, 1, "the panel is open")
        lock()
        XCTAssertEqual(states.last, .closed)
    }

    // MARK: - Every end

    /// Locked with a key and a button held, then `ending`: keys go on, the windows close, the pointer's tap goes. `blind`: the
    /// releases of what was swallowed go on too. `keyReleased`: `ending` let go of the key itself.
    private func assertEnds(_ what: String, blind: Bool, keyReleased: Bool = false, file: StaticString = #filePath,
                            line: UInt = #line, _ ending: () -> Void) {
        start()
        lock(CleaningLockSettings(locksPointer: true), file: file, line: line)
        XCTAssertFalse(down(0), what, file: file, line: line)
        ending()
        pump()
        XCTAssertFalse(isLocked, what, file: file, line: line)
        XCTAssertEqual(screens.last, .closed, what, file: file, line: line)
        XCTAssertEqual(screens.filter { $0 == .closed }.count, 1, "\(what): closed once", file: file, line: line)
        XCTAssertFalse(pointer.isRunning, what, file: file, line: line)
        if tap.isRunning {
            XCTAssertTrue(down(7), "\(what): a new press goes on", file: file, line: line)
            if !keyReleased {
                XCTAssertEqual(up(0), blind, "\(what): the release of the swallowed press", file: file, line: line)
            }
        }
        // Twice is safe.
        _ = h.engine.execute(.endCleaningLock, from: .ui)
        XCTAssertEqual(screens.filter { $0 == .closed }.count, 1, "\(what): still once", file: file, line: line)
    }

    func testTheDeadlineEndsIt() {
        assertEnds("deadline", blind: false) { advance(121) }
    }

    func testBothCommandKeysEndIt() {
        assertEnds("⌘ keys", blind: false, keyReleased: true) {
            XCTAssertNil(event(55, .flagsChanged, leftCommand))
            XCTAssertNil(event(54, .flagsChanged, bothCommands))
            guard case .cleaningLock(let state) = h.engine.execute(.getCleaningLock, from: .ui) else { return XCTFail("no state") }
            XCTAssertEqual(state.running?.commandProgress, 0, "key A is still held")
            XCTAssertFalse(event(0, .keyUp, bothCommands) != nil)
            advance(1.5)
            guard case .cleaningLock(let later) = h.engine.execute(.getCleaningLock, from: .ui) else { return XCTFail("no state") }
            XCTAssertEqual(later.running?.commandProgress, 0.5)
            XCTAssertEqual(later.running?.secondsLeft, 118.5)
            advance(1.5)
            // The timer finds it with no event at all.
            pump(0.1)
            XCTAssertNil(event(54, .flagsChanged, leftCommand), "their releases are swallowed")
            XCTAssertNil(event(55, .flagsChanged, []))
        }
    }

    func testTheButtonEndsIt() {
        assertEnds("button", blind: false) { XCTAssertEqual(h.engine.execute(.endCleaningLock, from: .ui), .ok) }
    }

    func testPauseEndsIt() {
        assertEnds("Pause", blind: false) { _ = h.engine.execute(.setPaused(paused: true), from: .ui) }
        XCTAssertTrue(h.engine.status.paused, "the user's Pause stays")
    }

    private func post(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
    }

    func testSleepEndsIt() {
        assertEnds("sleep", blind: true) { post(NSWorkspace.willSleepNotification) }
        post(NSWorkspace.didWakeNotification)
    }

    func testScreensSleepingEndsIt() {
        assertEnds("screens sleep", blind: true) { post(NSWorkspace.screensDidSleepNotification) }
        post(NSWorkspace.screensDidWakeNotification)
    }

    func testTheSessionLeavingTheScreenEndsIt() {
        assertEnds("session", blind: true) { post(NSWorkspace.sessionDidResignActiveNotification) }
        post(NSWorkspace.sessionDidBecomeActiveNotification)
    }

    func testSecureInputEndsIt() {
        assertEnds("Secure Input", blind: true) { secure.set(true) }
    }

    func testADisabledKeyTapEndsIt() {
        assertEnds("disabled key tap", blind: true) {
            let disabled = CGEvent(source: nil)!
            h.engine.inputThread.performSync { [tap] in _ = tap!.handle(type: .tapDisabledByTimeout, event: disabled) }
        }
    }

    func testADisabledPointerTapEndsIt() {
        assertEnds("disabled pointer tap", blind: true) {
            h.engine.inputThread.performSync { [pointer] in pointer!.onDisabled?() }
        }
    }

    func testTheModuleSwitchedOffEndsIt() {
        assertEnds("module off", blind: true) {
            XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        }
        XCTAssertNil(tap.cleaning)
    }

    func testChangedSettingsEndItAndTheSameSettingsDoNot() {
        assertEnds("changed settings", blind: false) {
            XCTAssertEqual(h.engine.execute(.saveCleaningLock(settings: CleaningLockSettings(locksPointer: true)), from: .ui), .ok)
            XCTAssertTrue(isLocked)
            XCTAssertEqual(h.engine.execute(.saveCleaningLock(settings: CleaningLockSettings(minutes: 3)), from: .ui), .ok)
        }
    }

    func testAReloadThatChangesItsSettingsEndsIt() {
        assertEnds("reload", blind: false) {
            XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
            XCTAssertTrue(isLocked, "a reload that changes nothing of it")
            var settings = h.store.loadModuleSettings(id: "keyboard")
            CleaningLockSettings(minutes: 7).write(into: &settings)
            XCTAssertTrue(h.store.save(settings, id: "keyboard"))
            XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        }
    }

    func testAccessibilityTakenAwayEndsIt() {
        assertEnds("Accessibility", blind: true) { h.permissions.trusted = false }
    }

    func testQuitEndsIt() {
        assertEnds("Quit", blind: true) { h.engine.stop() }
        XCTAssertNil(tap.cleaning)
    }

    /// The main thread does nothing here: the test never runs its loop.
    func testAHungMainThreadDoesNotKeepTheKeyboard() {
        start()
        lock()
        XCTAssertFalse(down(0))
        advance(121)
        XCTAssertTrue(down(7))
        XCTAssertFalse(screens.contains(.closed), "main has not tidied up yet")
        pump()
        XCTAssertEqual(screens.last, .closed)
    }

    func testAStaleTidyUpDoesNotEndTheNextLock() {
        start()
        lock()
        advance(121)
        XCTAssertTrue(down(7))
        // Before main got to the first one's end.
        lock()
        pump()
        XCTAssertTrue(isLocked)
        XCTAssertFalse(down(0))
        XCTAssertFalse(h.engine.status.paused)
    }

    // MARK: - Found in the review

    func testAReleaseThatNeverComesIsForgottenAfterAWhile() {
        start()
        lock()
        XCTAssertFalse(down(0))
        XCTAssertEqual(h.engine.execute(.endCleaningLock, from: .ui), .ok)
        pump()
        XCTAssertTrue(h.engine.cleaning.watches)
        advance(CleaningLockController.releaseWait + 1)
        let limit = Date().addingTimeInterval(3)
        while h.engine.cleaning.watches, Date() < limit { pump(0.02) }
        XCTAssertFalse(h.engine.cleaning.watches)
        XCTAssertTrue(up(0))
        pump()
        XCTAssertNil(tap.cleaning)
    }

    func testAPointerTapThatFailsBeforeTheLockTakesHoldEndsIt() {
        start()
        let shown = h.engine.onCleaningScreen
        h.engine.onCleaningScreen = { [unowned self] state in
            if case .open = state { h.engine.inputThread.performSync { [pointer] in pointer!.onDisabled?() } }
            return shown?(state) ?? false
        }
        XCTAssertEqual(h.engine.execute(.saveCleaningLock(settings: CleaningLockSettings(locksPointer: true)), from: .ui), .ok)
        _ = h.engine.execute(.startCleaningLock, from: .ui)
        XCTAssertFalse(isLocked, "nobody could finish it with a click, and clicks would go on")
        pump()
        XCTAssertEqual(screens.last, .closed)
        XCTAssertFalse(pointer.isRunning)
        XCTAssertTrue(down(0))
    }

    func testAKeyGivenBackAfterTheLockIsNotJudgedAgain() {
        start()
        lock()
        XCTAssertFalse(down(0))
        XCTAssertEqual(h.engine.execute(.endCleaningLock, from: .ui), .ok)
        XCTAssertNotNil(event(0, .keyDown, marker: typingGivenBackMarker))
        XCTAssertNotNil(event(0, .keyUp, marker: typingGivenBackMarker))
        XCTAssertFalse(up(0), "the release of the press the lock took is still its own")
    }
}

/// The controller alone: its timer needs neither the tap nor main.
final class CleaningLockTimerTests: XCTestCase {
    private func ends(_ what: CleaningEnd, after change: (Atomic<TimeInterval>, Atomic<Bool>, Atomic<Bool>) -> Void) {
        let clock = Atomic<TimeInterval>(0), secure = Atomic(false), trusted = Atomic(true)
        let controller = CleaningLockController(environment: CleaningLockController.Environment(
            now: { clock.value }, secureInputIsOn: { secure.value }, isAccessibilityTrusted: { trusted.value }, watchInterval: 0.01))
        let ended = DispatchSemaphore(value: 0)
        let reason = Atomic<CleaningEnd?>(nil)
        controller.onEnded = {
            reason.set($0)
            ended.signal()
        }
        controller.begin(duration: 30, locksPointer: false)
        change(clock, secure, trusted)
        // Main waits here: it is hung, as far as the lock can tell.
        XCTAssertEqual(ended.wait(timeout: .now() + 5), .success, "\(what)")
        XCTAssertEqual(reason.value, what)
        XCTAssertEqual(ended.wait(timeout: .now() + 0.05), .timedOut, "told once")
    }

    func testTheTimerEndsItAtTheDeadlineAndForWhatNoEventTells() {
        ends(.time) { clock, _, _ in clock.set(30) }
        ends(.secureInput) { _, secure, _ in secure.set(true) }
        ends(.accessibility) { _, _, trusted in trusted.set(false) }
    }
}
