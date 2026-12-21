import XCTest
import DexterityCore
@testable import DexterityEngine

/// The key engine with the keyboard module and the engine (ADR-0048, #104): the armed and the unarmed path of the tap, and
/// every way out that must let go of what Dexterity holds. A fake tap and a fake poster: no real key is ever posted.
final class KeyEngineEngineTests: XCTestCase {
    private typealias K = KeyTest

    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private var poster = FakeKeyPoster()
    private let secure = Atomic(false)
    private let armedSet = Atomic<[any KeyRecognizer]>([K.TapOrHold(), K.DoublePress()])
    private var module: KeyboardModule!
    private var rulesMade = 0

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(armed: Bool = true, watch: TimeInterval = 0.02) {
        let secure = self.secure
        let armedSet = self.armedSet
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster,
                                secureInputIsOn: { secure.value }, now: K.now, watchInterval: watch,
                                modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags },
                                recognizers: { _ in armedSet.value })
        poster.keyboard = tap.keyboard
        h = EngineHarness(keyboardModule: module)
        h.engine.start()
        h.engine.frontApp.bundleID.set("test.front")
        if armed { armSet() }
    }

    /// Any change of the rules makes the module look at what it arms again.
    private func armSet(_ recognizers: [any KeyRecognizer]? = nil) {
        if let recognizers { armedSet.set(recognizers) }
        rulesMade += 1
        let rule = Rule(name: "Rule \(rulesMade)", trigger: .keyboardShortcut(combo: KeyCombo(key: "f\(rulesMade % 12 + 1)", modifiers: [.cmd])),
                        actions: [.showHUD(text: "x")])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
    }

    private func now() -> TimeInterval { K.now() }

    /// A held Command (a tap key with another key pressed) and a key that waits.
    private func holdCommandAndWait() {
        XCTAssertEqual(tap.deliver(.down(K.tapKey, at: now())), .swallow)
        guard case .replace(let events)? = tap.deliver(.down(4, at: now())) else { return XCTFail("the hold did not match") }
        XCTAssertEqual(events.map(\.code), [K.command, 4])
        XCTAssertEqual(tap.deliver(.down(K.doubleKey, at: now())), .swallow, "waits")
    }

    private func assertEnded(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let before = poster.codes
        XCTAssertEqual(before, ["55u"], "\(what): Command let go, once", file: file, line: line)
        // Nothing that waited is typed later, after its time was long up.
        Thread.sleep(forTimeInterval: 0.25)
        XCTAssertEqual(poster.codes, before, "\(what): nothing is typed or posted later", file: file, line: line)
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"], "\(what): posted only on the input thread", file: file, line: line)
        XCTAssertEqual(tap.deliver(.up(K.doubleKey, at: now())), tap.isArmed ? .pass : nil, "\(what): the up of the key that was dropped goes on (no fate outlives an end)", file: file, line: line)
    }

    // MARK: - The unarmed path is today's

    private func cgKey(_ code: CGKeyCode, down: Bool = true, autorepeat: Bool = false) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        if autorepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        return event
    }

    func testWithoutAnArmedSetTheTapIsExactlyTheOldKeyDownOnlyTap() {
        XCTAssertEqual(KeyEventTap.eventMask(armed: false), CGEventMask(1 << CGEventType.keyDown.rawValue), "key-downs only")
        let tap = KeyEventTap()
        var asked: [KeyCombo] = []
        var swallow = false
        tap.onKey = { asked.append($0); return swallow }
        // Ups and modifier changes are never looked at, whatever else is set.
        XCTAssertTrue(tap.handle(type: .keyUp, event: cgKey(12, down: false)) != nil)
        XCTAssertTrue(tap.handle(type: .flagsChanged, event: cgKey(55)) != nil)
        XCTAssertEqual(asked, [])
        // Downs go as before: asked once, swallowed with its auto-repeat, then not.
        swallow = true
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(12)) == nil)
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(12, autorepeat: true)) == nil)
        XCTAssertEqual(asked.count, 1)
        swallow = false
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(13)) != nil)
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(12, autorepeat: true)) != nil, "no longer the swallowed combo")
    }

    func testTheKeyboardModuleLeavesTheTapUnarmedWithoutRecognizers() {
        armedSet.set([])
        start(armed: false)
        armSet()
        XCTAssertFalse(tap.isArmed, "no recognizer: the tap stays on the key-down-only path")
        armSet([K.TapOrHold()])
        XCTAssertTrue(tap.isArmed)
        armSet([])
        XCTAssertFalse(tap.isArmed, "and back")
    }

    func testTheArmedTapListensToUpsAndModifierChangesToo() {
        let mask = KeyEventTap.eventMask(armed: true)
        XCTAssertNotEqual(mask & CGEventMask(1 << CGEventType.keyUp.rawValue), 0)
        XCTAssertNotEqual(mask & CGEventMask(1 << CGEventType.flagsChanged.rawValue), 0)
        XCTAssertNotEqual(mask & CGEventMask(1 << CGEventType.keyDown.rawValue), 0)
        XCTAssertEqual(mask & CGEventMask(1 << CGEventType.leftMouseDown.rawValue), 0, "nothing else")
    }

    func testTheArmedTapAnswersWithTheEnginesDecision() {
        let tap = KeyEventTap()
        var posted: [[KeyEvent]] = []
        tap.replacementPoster = { _, events in posted.append(events) }
        var decision = KeyDecision.swallow
        var rules = 0
        tap.onKey = { _ in rules += 1; return false }
        tap.onKeyEvent = { _ in decision }
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(12)) == nil, "swallowed")
        decision = .replace([.down(1, at: 0), .up(1, at: 0)])
        XCTAssertTrue(tap.handle(type: .keyUp, event: cgKey(12, down: false)) == nil)
        XCTAssertEqual(posted.map { $0.map(\.code) }, [[1, 1]], "the replacement goes out through the tap, in place of the event")
        decision = .pass
        XCTAssertTrue(tap.handle(type: .keyUp, event: cgKey(12, down: false)) != nil)
        XCTAssertEqual(rules, 0, "an up never asks a rule")
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(12)) != nil)
        XCTAssertEqual(rules, 1, "a down the engine lets pass still asks the rules")
        // Our own keys never come back to the engine.
        let own = cgKey(12)
        own.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        decision = .swallow
        XCTAssertTrue(tap.handle(type: .keyDown, event: own) != nil)
    }

    func testTheSwitcherHoldingCommandKeepsPriorityOverTheEngine() {
        let tap = KeyEventTap()
        var asked = 0
        tap.onKeyEvent = { _ in asked += 1; return .pass }
        tap.swallowsKey = { true }
        XCTAssertTrue(tap.handle(type: .keyDown, event: cgKey(12)) == nil)
        XCTAssertEqual(asked, 0, "swallowed before the engine saw it")
    }

    func testAKeyEventIsReadWithNothingButTheEssentials() {
        let event = cgKey(55)
        event.flags = [.maskCommand]
        let read = KeyEvent(type: .flagsChanged, event: event, time: 3)
        XCTAssertEqual(read.code, 55)
        XCTAssertEqual(read.kind, .flagsChanged)
        XCTAssertEqual(read.time, 3)
        XCTAssertEqual(read.flags.rawValue & KeyFlags.command.rawValue, KeyFlags.command.rawValue)
        let made = KeyEvent.down(4, at: 0, flags: [.shift]).makeCGEvent()
        XCTAssertEqual(made?.getIntegerValueField(.eventSourceUserData), syntheticEventMarker, "marked as Dexterity's own")
    }

    func testAModifierChangeIsPostedAsAModifierChange() {
        for (name, event) in [("down", KeyEvent(code: 56, kind: .flagsChanged, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 0)),
                              ("up", KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 0)),
                              ("unknown", KeyEvent(code: 9999, kind: .flagsChanged, flags: [.shift], time: 0))] {
            let made = event.makeCGEvent()
            XCTAssertNotNil(made, "\(name): never dropped")
            XCTAssertEqual(made?.type, .flagsChanged, "\(name): a modifier change, not a key down or up")
            XCTAssertEqual(made?.flags.rawValue, event.flags.rawValue, name)
            XCTAssertEqual(made?.getIntegerValueField(.eventSourceUserData), syntheticEventMarker, name)
        }
        XCTAssertEqual(KeyEvent.down(4, at: 0).makeCGEvent()?.type, .keyDown)
        XCTAssertEqual(KeyEvent.up(4, at: 0).makeCGEvent()?.type, .keyUp)
    }

    func testStoppingTheModuleDoesNotInstallTheArmedTapAgain() {
        start()
        let before = tap.reinstalls
        XCTAssertGreaterThan(before, 0, "arming installed it again once")
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertEqual(tap.reinstalls, before, "stopped first, then disarmed: no stop and start in between")
        XCTAssertFalse(tap.isRunning)
    }

    func testTheArmedSetIsComparedInOrder() {
        let engine = KeyEngine(poster: poster, environment: KeyEngine.Environment(mayWait: { true }, secureInputIsOn: { false }, now: K.now))
        XCTAssertTrue(engine.configure([K.TapOrHold(), K.DoublePress()]))
        XCTAssertFalse(engine.configure([K.TapOrHold(), K.DoublePress()]))
        XCTAssertTrue(engine.configure([K.DoublePress(), K.TapOrHold()]), "order is precedence")
        XCTAssertTrue(engine.configure([K.DoublePress()]))
    }

    func testTypingCannotPushTheWatchOutWhileAKeyIsHeld() {
        let secure = Atomic(false)
        let input = InputThread()
        input.startAndWait()
        defer { input.cancel() }
        let engine = KeyEngine(poster: poster, environment: KeyEngine.Environment(
            mayWait: { true }, secureInputIsOn: { secure.value }, now: K.now))
        input.performSync {
            engine.configure([K.TapOrHold(maxWait: 1)])
            _ = engine.handle(.down(K.tapKey, at: K.now()))
            _ = engine.handle(.down(4, at: K.now()))   // Command is held now
        }
        XCTAssertEqual(input.performSync { engine.heldCount }, 1)
        // Secure Input comes on: `handle` never looks at it, only the watch does, 0.25 s after the key became held.
        secure.set(true)
        let start = K.now()
        var released: TimeInterval?
        while K.now() - start < 1.0 {
            input.performSync { _ = engine.handle(.down(5, at: K.now())) }   // typing every 50 ms
            if released == nil, poster.codes.contains("55u") { released = K.now() - start }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let at = released ?? 9
        // A watch pushed out by every key would fire only after the typing (more than 1 s): anything well under that is the
        // original deadline. 0.6 s leaves room for a slow CI runner (one took 0.353 s), and still catches the bug.
        XCTAssertLessThanOrEqual(at, KeyEngine.defaultWatchInterval + 0.35, "near the original deadline, not 0.25 s after the last key")
        XCTAssertEqual(poster.codes.filter { $0 == "55u" }.count, 1)
    }

    // MARK: - Review round 3

    private func runningEngine(mayWait: Atomic<Bool> = Atomic(true), secure: Atomic<Bool> = Atomic(false),
                               flags: @escaping () -> KeyFlags? = { nil }, watch: TimeInterval = 0.02,
                               _ body: (KeyEngine, InputThread) -> Void) {
        let input = InputThread()
        input.startAndWait()
        defer { input.cancel() }
        let engine = KeyEngine(poster: poster, environment: KeyEngine.Environment(
            mayWait: { mayWait.value }, secureInputIsOn: { secure.value }, now: K.now, watchInterval: watch, modifierFlags: flags))
        body(engine, input)
    }

    func testAWaitingKeyIsNeverTypedWhenKeysMayNotWaitAnyMore() {
        let mayWait = Atomic(true)
        runningEngine(mayWait: mayWait, watch: 5) { engine, input in
            input.performSync {
                engine.configure([K.TapOrHold(maxWait: 1)])
                XCTAssertEqual(engine.handle(.down(K.tapKey, at: K.now())), .swallow, "Q waits")
            }
            mayWait.set(false)   // the app switcher holds Command now
            let decision = input.performSync { engine.handle(.up(K.tapKey, at: K.now())) }
            XCTAssertEqual(decision, .pass, "its up goes on as an orphan; nothing of the key itself is typed")
            XCTAssertEqual(poster.codes, [], "nothing was posted either")
            XCTAssertEqual(input.performSync { engine.waitingCount }, 0)
        }
    }

    func testSecureInputWhileOnlyAnUpIsPendingEndsItAndTheLaterUpGoesOn() {
        let secure = Atomic(false)
        runningEngine(secure: secure) { engine, input in
            input.performSync {
                engine.configure([K.Instant()])
                guard case .replace = engine.handle(.down(104, at: K.now())) else { return XCTFail("matched at once") }
            }
            XCTAssertEqual(input.performSync { engine.heldCount }, 0, "nothing is held: only the up is pending")
            secure.set(true)
            Thread.sleep(forTimeInterval: 0.15)     // the watch runs
            secure.set(false)
            XCTAssertEqual(input.performSync { engine.handle(.up(104, at: K.now())) }, .pass, "the stale fate is gone: a real up is never swallowed")
        }
    }

    func testAnEndLetsGoWithTheModifiersThatAreReallyDown() {
        let shift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        runningEngine(flags: { [] }) { engine, input in
            input.performSync {
                engine.configure([K.TapOrHold(maxWait: 1)])
                _ = engine.handle(KeyEvent(code: K.tapKey, kind: .down, flags: shift, time: K.now()))
                _ = engine.handle(KeyEvent(code: 4, kind: .down, flags: shift, time: K.now()))
                engine.endAll()
            }
        }
        XCTAssertEqual(poster.codes, ["55u"])
        XCTAssertFalse(poster.events[0].flags.contains(.shift), "Shift went up unseen: the release must not put it back")
    }

    func testKeysThatMayNotWaitEndTheEngineInOrderWithTheEvent() {
        let mayWait = Atomic(true)
        let command = KeyFlags.command.union(KeyFlags(rawValue: 0x8))
        runningEngine(mayWait: mayWait, watch: 5) { engine, input in
            input.performSync {
                engine.configure([K.TapOrHold(maxWait: 1)])
                _ = engine.handle(.down(K.tapKey, at: K.now()))
                _ = engine.handle(.down(4, at: K.now()))   // Command is held
            }
            mayWait.set(false)
            let q = KeyEvent(code: 12, kind: .down, flags: command, time: K.now())
            let decision = input.performSync { engine.handle(q) }
            guard case .replace(let events) = decision else { return XCTFail("one replacement: \(decision)") }
            XCTAssertEqual(events.map(\.code), [55, 12], "Command is let go BEFORE Q, in one list")
            XCTAssertEqual(events[0].isDown, false)
            XCTAssertFalse(events[1].flags.contains(.command), "Q no longer carries Command")
            XCTAssertEqual(poster.codes, [], "nothing goes out at the HID tap: it would pass the event")
        }
    }

    func testPressingTheModifierTheEndLetsGoKeepsThatPress() {
        let mayWait = Atomic(true)
        runningEngine(mayWait: mayWait, watch: 5) { engine, input in
            input.performSync {
                engine.configure([K.TapOrHold(maxWait: 1)])
                _ = engine.handle(.down(K.tapKey, at: K.now()))
                _ = engine.handle(.down(4, at: K.now()))   // Command is held by the engine
            }
            mayWait.set(false)
            let press = KeyEvent(code: K.command, kind: .flagsChanged, flags: K.commandDown, time: K.now())
            let decision = input.performSync { engine.handle(press) }
            guard case .replace(let events) = decision else { return XCTFail("one replacement: \(decision)") }
            XCTAssertEqual(events.map(\.code), [55, 55])
            XCTAssertEqual(events[0].isDown, false, "the engine's Command goes first")
            XCTAssertEqual(events[1].isDown, true, "the user's own Command press stays a press")
            XCTAssertTrue(events[1].flags.contains(.command))
        }
    }

    func testAQueuedUpIsPostedBeforeTheKeyThatEndedTheWait() {
        let mayWait = Atomic(true)
        runningEngine(mayWait: mayWait, watch: 5) { engine, input in
            input.performSync {
                engine.configure([K.TapOrHold(maxWait: 1)])
                XCTAssertEqual(engine.handle(.down(4, at: K.now())), .pass)
                XCTAssertEqual(engine.handle(.down(K.tapKey, at: K.now())), .swallow)
                XCTAssertEqual(engine.handle(.up(4, at: K.now())), .swallow, "behind the waiting key")
            }
            mayWait.set(false)
            let decision = input.performSync { engine.handle(.down(4, at: K.now())) }
            guard case .replace(let events) = decision else { return XCTFail("\(decision)") }
            XCTAssertEqual(events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }, ["4u", "4d"], "the old up before the new down")
            XCTAssertEqual(poster.codes, [])
        }
    }

    func testARecognizerThatNeverWaitsMatchesOnTheDownItself() {
        runningEngine { engine, input in
            input.performSync { engine.configure([K.Instant(maxWait: 0)]) }
            guard case .replace(let events) = input.performSync({ engine.handle(.down(104, at: K.now())) }) else {
                return XCTFail("matched on the down")
            }
            XCTAssertEqual(events.map(\.code), [6, 6])
        }
    }

    func testAQueuedReleaseAtAnEndUsesTheModifiersReallyDown() {
        let shift: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        runningEngine(flags: { [] }) { engine, input in
            let waits = K.Scripted(id: "waits", maxWait: 1) { $0.first?.code == 7 ? .maybe : .no }
            input.performSync {
                engine.configure([waits, K.TapOrHold(maxWait: 1)])
                _ = engine.handle(KeyEvent(code: K.tapKey, kind: .down, flags: shift, time: K.now()))
                _ = engine.handle(KeyEvent(code: 4, kind: .down, flags: shift, time: K.now()))   // Command held
                _ = engine.handle(KeyEvent(code: 7, kind: .down, flags: shift.union(K.commandDown), time: K.now()))   // waits
                _ = engine.handle(KeyEvent(code: K.tapKey, kind: .up, flags: shift.union(K.commandDown), time: K.now()))  // queued
                engine.endAll()
            }
        }
        XCTAssertEqual(poster.codes, ["55u"])
        XCTAssertFalse(poster.events[0].flags.contains(.shift), "Shift went up unseen")
    }

    // MARK: - Fail open

    func testWhenKeysMayNotWaitTheyGoOnAsTyped() {
        start()
        XCTAssertEqual(tap.deliver(.down(K.tapKey, at: now())), .swallow, "front app known, nothing paused: it waits")
        XCTAssertEqual(tap.deliver(.up(K.tapKey, at: now()))?.isReplace, true)
        // Paused.
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(tap.deliver(.down(K.tapKey, at: now())), .pass, "paused")
        XCTAssertEqual(tap.deliver(.up(K.tapKey, at: now())), .pass)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        // Dexterity's own windows in front.
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertEqual(tap.deliver(.down(K.tapKey, at: now())), .pass, "Dexterity in front")
        XCTAssertEqual(tap.deliver(.up(K.tapKey, at: now())), .pass)
        // Unknown front app.
        h.engine.frontApp.bundleID.set(nil)
        XCTAssertEqual(tap.deliver(.down(K.tapKey, at: now())), .pass, "unknown")
        XCTAssertEqual(tap.deliver(.up(K.tapKey, at: now())), .pass)
        XCTAssertEqual(poster.codes, [])
    }

    // MARK: - The timer

    func testATimerDecidesAWaitingKeyOnTheInputThreadAsTyped() {
        start()
        XCTAssertEqual(tap.deliver(.down(K.doubleKey, at: now())), .swallow)
        let done = expectation(description: "typed")
        DispatchQueue.global().async {
            while self.poster.codes.isEmpty { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(poster.codes, ["101d"], "posted when its time was up")
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"])
        XCTAssertEqual(tap.deliver(.up(K.doubleKey, at: now())), .pass, "its up follows")
    }

    // MARK: - Every end (ADR-0048, rule 6)

    func testTheModuleStoppingLetsGoOfCommandAndForgetsTheWaitingKey() {
        start()
        holdCommandAndWait()
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        assertEndedAfterStop("module off")
    }

    /// The module is stopped: the tap is gone, so the dropped key's up is checked on the module's engine no more.
    private func assertEndedAfterStop(_ what: String) {
        XCTAssertEqual(poster.codes, ["55u"], "\(what): Command let go, once")
        Thread.sleep(forTimeInterval: 0.25)
        XCTAssertEqual(poster.codes, ["55u"], "\(what): nothing later")
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"])
        XCTAssertFalse(tap.isRunning)
        XCTAssertFalse(tap.isArmed)
    }

    func testPauseEnds() {
        start()
        holdCommandAndWait()
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        assertEnded("pause")
    }

    func testSleepDisplaySleepAndSessionSwitchEnd() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            tearDown()
            tap = ArmedFakeKeyTap()
            poster = FakeKeyPoster()
            start()
            holdCommandAndWait()
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            h.engine.inputThread.performSync {}
            assertEnded(name.rawValue)
        }
    }

    func testAReloadThatChangesTheArmedSetEnds() {
        start()
        holdCommandAndWait()
        armSet([K.DoublePress()])
        assertEnded("armed set changed")
    }

    func testAReloadThatKeepsTheArmedSetEndsNothing() {
        armedSet.set([K.TapOrHold(maxWait: 1), K.DoublePress(maxWait: 1)])  // slow machines: nothing times out meanwhile
        start()
        holdCommandAndWait()
        armSet()
        XCTAssertEqual(poster.codes, [], "the same set: Command stays held")
        // The up waits behind the key that waits (the order of the typing), then lets Command go through the tap.
        XCTAssertEqual(tap.deliver(.up(K.tapKey, at: now()))?.codes, ["101d", "55u"])
    }

    func testSecureInputTurningOnEnds() {
        start()
        holdCommandAndWait()
        secure.set(true)
        let done = expectation(description: "ended")
        DispatchQueue.global().async {
            while self.poster.codes.isEmpty { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        assertEnded("Secure Input")
    }

    func testMacOSDisablingTheTapEnds() {
        start()
        holdCommandAndWait()
        tap.disable()
        assertEnded("tap disabled")
    }

    func testQuitEnds() {
        start()
        holdCommandAndWait()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["55u"], "Command is up before stop returns")
        Thread.sleep(forTimeInterval: 0.25)
        XCTAssertEqual(poster.codes, ["55u"])
        XCTAssertFalse(tap.isRunning)
    }

    func testEndingTwiceLetsGoOnce() {
        start()
        holdCommandAndWait()
        tap.disable()
        tap.disable()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["55u"])
    }

    func testEndKeysOfAModuleThatIsNotRunningDoesNothing() {
        start()
        module.stop()
        module.endKeys()
        XCTAssertEqual(poster.codes, [])
    }

    // MARK: - Privacy (ADR-0015)

    func testTheKeyEngineNeverLogsOrPrintsAnything() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = ["Sources/DexterityCore/Keyboard/KeyArbiter.swift", "Sources/DexterityCore/Keyboard/KeyEvent.swift",
                     "Sources/DexterityEngine/Input/KeyEngine.swift"]
        for file in files {
            let source = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
                XCTAssertNil(source.range(of: word), "\(file) must not use \(word): keys are never logged")
            }
        }
        // The tap logs only that it could not be (re)created: no key, no interpolation, no other sink.
        let tapSource = try String(contentsOf: kit.appendingPathComponent("Sources/DexterityEngine/Input/KeyEventTap.swift"), encoding: .utf8)
        for word in ["print(", "NSLog", "os_log", "Logger(", "debugPrint", "dump("] {
            XCTAssertNil(tapSource.range(of: word), "KeyEventTap.swift must not use \(word)")
        }
        for file in files + ["Sources/DexterityEngine/Input/KeyEventTap.swift"] {
            let source = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for line in source.components(separatedBy: "\n") {
                guard let range = line.range(of: "dexLog(") else { continue }
                XCTAssertFalse(line[range.upperBound...].contains("\\("), "no interpolation in a log line: \(line)")
            }
        }
        XCTAssertEqual(tapSource.components(separatedBy: "dexLog(").count - 1, 2, "could not create the tap; could not install it again")
    }
}

private extension KeyDecision {
    var isReplace: Bool { if case .replace = self { return true } else { return false } }
    var codes: [String] {
        guard case .replace(let events) = self else { return [] }
        return events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }
    }
}
