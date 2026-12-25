import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// The cases the review of #110 asked for, with the real keyboard module and engine where they matter. Fakes only: no key is
/// posted, nothing of this Mac is read and its layout is never switched.
final class ModifierTapReviewEngineTests: XCTestCase {
    private var h: EngineHarness!
    private let secure = Atomic(false)
    private let layouts = FakeKeyboardLayouts()
    private var notices: [String] = []
    private let tapRule = Trigger.modifierTap(key: .rightCommand)

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(keyboardModule: DexterityModule? = nil) {
        let secure = self.secure
        h = EngineHarness(keyboardModule: keyboardModule, clipboard: FakeClipboard(), inputMethods: FakeInputMethods(),
                          secureInput: { secure.value }, keyboardLayouts: layouts)
        h.engine.onShowHUD = { [weak self] in self?.notices.append($0) }
        h.engine.start()
        h.engine.frontApp.activated("test.front")
    }

    private func save(_ rule: Rule, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.activated("test.front")
    }

    private func settle() { h.drainActions() }

    // MARK: - Events held back and played again

    private struct Keys {
        let module: KeyboardModule
        let tap: KeyEventTap
        let mouse: FakePointerActivity
        let system: FakeTypingSystem
    }

    private func startWithRealTap() -> Keys {
        let mouse = FakePointerActivity(), tap = KeyEventTap(installs: false), system = FakeTypingSystem()
        let module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: FakeKeyPoster(), secureInputIsOn: { false },
                                    now: KeyTest.now, watchInterval: 0.05, modifierFlags: { [] }, typingSystem: system,
                                    pointerActivity: mouse)
        start(keyboardModule: module)
        tap.eventPoster = { _, _ in }
        save(Rule(name: "t", trigger: tapRule, actions: [.hideFrontApp]))
        return Keys(module: module, tap: tap, mouse: mouse, system: system)
    }

    private func deliver(_ event: CGEvent, to tap: KeyEventTap) {
        h.engine.inputThread.performSync { _ = tap.handle(type: event.type, event: event) }
    }

    private func command(down: Bool, stampedSecondsAgo: TimeInterval? = nil,
                         from now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> CGEvent {
        let flags = down ? KeyFlags.flags(forModifierCode: 54)! : []
        let event = TypingKeys.event(54, down: true, flags: CGEventFlags(rawValue: flags.rawValue))
        event.type = .flagsChanged
        if let stampedSecondsAgo {
            event.timestamp = now - UInt64(stampedSecondsAgo * 1e9)
        }
        return event
    }

    private func pressedDuringAnInsertion(held: TimeInterval) throws {
        let keys = startWithRealTap()
        XCTAssertEqual(h.engine.execute(.saveSnippet(snippet: Snippet(name: "s", abbreviation: "zz", text: "hello")), from: .ui), .ok)
        h.engine.frontApp.activated("test.front")
        let z = TypingKeys.code(for: "z")
        for _ in 0..<2 {
            deliver(TypingKeys.event(z, down: true, characters: "z"), to: keys.tap)
            deliver(TypingKeys.event(z, down: false), to: keys.tap)
        }
        XCTAssertTrue(h.engine.inputThread.performSync { keys.module.typingController?.isInserting ?? false })
        // Held for `held` by the events' own times; no real pause, which a slow machine would stretch past the watchdog.
        deliver(command(down: true, stampedSecondsAgo: held), to: keys.tap)
        deliver(command(down: false, stampedSecondsAgo: 0), to: keys.tap)
        let wake = TypingKeys.event(127, down: false)
        wake.setIntegerValueField(.eventSourceUserData, value: typingWakeMarker)
        deliver(wake, to: keys.tap)
        settle()
        XCTAssertEqual(keys.mouse.asked, 0, "never a candidate")
        XCTAssertTrue(h.handler.take().isEmpty)
    }

    func testAHeldCommandPlayedAgainAfterAnInsertionIsNoQuickPress() throws {
        try pressedDuringAnInsertion(held: 0.6)
    }

    func testEvenAQuickPressPlayedAgainDoesNotCount() throws {
        try pressedDuringAnInsertion(held: 0.05)
    }

    /// The insertion is abandoned (no wake): the keys are posted again and come back through the tap as typed keys.
    func testKeysGivenBackByAnAbandonedInsertionAreTypedKeysThatMakeNoQuickPress() {
        let keys = startWithRealTap()
        let shortcut = KeyCombo(key: "k", modifiers: [.ctrl, .opt])
        save(Rule(name: "s", trigger: .keyboardShortcut(combo: shortcut), actions: [.minimizeFrontWindow]))
        XCTAssertEqual(h.engine.execute(.saveSnippet(snippet: Snippet(name: "s", abbreviation: "zz", text: "hello")), from: .ui), .ok)
        h.engine.frontApp.activated("test.front")
        let z = TypingKeys.code(for: "z")
        for _ in 0..<2 {
            deliver(TypingKeys.event(z, down: true, characters: "z"), to: keys.tap)
            deliver(TypingKeys.event(z, down: false), to: keys.tap)
        }
        deliver(command(down: true, stampedSecondsAgo: 0.6), to: keys.tap)
        deliver(command(down: false, stampedSecondsAgo: 0), to: keys.tap)
        for down in [true, false] {
            deliver(TypingKeys.event(KeyCodes.code(for: "k")!, down: down, flags: [.maskControl, .maskAlternate]), to: keys.tap)
        }
        XCTAssertTrue(h.handler.take().isEmpty, "everything waits")
        h.engine.inputThread.performSync { keys.module.typingController?.watchdogFired() }
        let back = keys.system.posted
        // First what completed the abbreviation, then what waited, as it was typed.
        XCTAssertEqual(back.suffix(4).map(\.type), [.flagsChanged, .flagsChanged, .keyDown, .keyUp], "the order of the typing")
        XCTAssertFalse(back.suffix(4).contains { $0.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker })
        for event in back { deliver(event, to: keys.tap) }
        settle()
        XCTAssertEqual(h.handler.take(), [.minimizeFrontWindow], "the shortcut still works; the 0.6 s Command does not")
        XCTAssertEqual(keys.mouse.asked, 0)
    }

    /// Command still held when its down comes back: its up arrives live, right after.
    func testAModifierStillHeldWhenItsDownIsGivenBackIsNoQuickPress() {
        let keys = startWithRealTap()
        XCTAssertEqual(h.engine.execute(.saveSnippet(snippet: Snippet(name: "s", abbreviation: "zz", text: "hello")), from: .ui), .ok)
        h.engine.frontApp.activated("test.front")
        let z = TypingKeys.code(for: "z")
        for _ in 0..<2 {
            deliver(TypingKeys.event(z, down: true, characters: "z"), to: keys.tap)
            deliver(TypingKeys.event(z, down: false), to: keys.tap)
        }
        deliver(command(down: true), to: keys.tap)
        h.engine.inputThread.performSync { keys.module.typingController?.watchdogFired() }
        for event in keys.system.posted {
            event.timestamp = DispatchTime.now().uptimeNanoseconds
            deliver(event, to: keys.tap)
        }
        deliver(command(down: false, stampedSecondsAgo: 0), to: keys.tap)
        settle()
        XCTAssertTrue(h.handler.take().isEmpty)
        XCTAssertEqual(keys.mouse.asked, 0)
    }

    /// The down went by before the keys were held: the press must be dropped as the up is taken, before it is played again.
    func testTheTapSaysWhenAKeyIsTakenAndAfterOneIsPlayedAgain() {
        final class Sink: TypedKeySink {
            var held: [CGEvent] = []
            var takesKeys = true
            func takes(_ event: CGEvent) -> Bool { if takesKeys { held.append(event) }; return takesKeys }
            func goingOn(_ event: CGEvent) -> Bool { true }
            func wake(post: (CGEvent) -> Void, replay: (CGEvent) -> Void) {
                takesKeys = false
                for event in held { replay(event) }
            }
            func tapFailed() {}
        }
        let tap = KeyEventTap(installs: false), sink = Sink()
        var log: [String] = []
        tap.typing = sink
        tap.eventPoster = { _, _ in }
        tap.onKeyEvent = { log.append($0.isDown == true ? "down" : "up"); return .pass }
        tap.onDelayedKey = { log.append("spoil") }
        _ = tap.handle(type: .flagsChanged, event: command(down: false))
        XCTAssertEqual(log, ["spoil"])
        log = []
        let wake = TypingKeys.event(127, down: false)
        wake.setIntegerValueField(.eventSourceUserData, value: typingWakeMarker)
        _ = tap.handle(type: .keyUp, event: wake)
        XCTAssertEqual(log, ["up", "spoil"])
    }

    func testEventsThatArriveSqueezedTogetherAreNoQuickPress() {
        let keys = startWithRealTap()
        keys.mouse.quiet = 100
        // One moment for the arrivals and the stamps: a pause of the machine between two lines changes nothing.
        let now = DispatchTime.now().uptimeNanoseconds
        h.engine.inputThread.performSync { keys.tap.clock = { TimeInterval(now) / 1e9 } }
        deliver(command(down: true, stampedSecondsAgo: 0.6, from: now), to: keys.tap)
        deliver(command(down: false, stampedSecondsAgo: 0, from: now), to: keys.tap)
        settle()
        XCTAssertTrue(h.handler.take().isEmpty, "held 0.6 s, delivered at once after a stall")
        deliver(command(down: true, stampedSecondsAgo: 0, from: now), to: keys.tap)
        deliver(command(down: false, stampedSecondsAgo: 0, from: now), to: keys.tap)
        settle()
        XCTAssertFalse(h.handler.take().isEmpty, "the control")
    }

    // MARK: - What the system is asked (fake reads)

    func testTheLiveDependenciesReadTheSystem() throws {
        let module = try XCTUnwrap(EngineDependencies.live.makeModules().compactMap { $0 as? KeyboardModule }.first)
        XCTAssertTrue(module.pointerActivity is SystemPointerActivity)
        XCTAssertTrue(EngineDependencies.live.keyboardLayouts is SystemKeyboardLayouts)
    }

    func testKeyDownsOfTheKeyboardScrollingAndHeldButtonsAreActivity() {
        var recent: [(CGEventSourceStateID, CGEventType)] = []
        var activity = SystemPointerActivity()
        activity.buttonState = { _, _ in false }
        activity.secondsSince = { state, type in recent.contains { $0.0 == state && $0.1 == type } ? 0.1 : 50 }
        XCTAssertEqual(activity.secondsSinceActivity(), 50)
        for (state, type) in [(CGEventSourceStateID.hidSystemState, CGEventType.keyDown), (.combinedSessionState, .scrollWheel),
                              (.combinedSessionState, .leftMouseDown)] {
            recent = [(state, type)]
            XCTAssertEqual(activity.secondsSinceActivity(), 0.1, "\(type.rawValue)")
        }
        recent = [(.combinedSessionState, .keyDown)]
        XCTAssertEqual(activity.secondsSinceActivity(), 50, "a key an app posted does not count")
        activity.buttonState = { _, button in button == .right }
        XCTAssertEqual(activity.secondsSinceActivity(), 0)
    }

    func testAKeyIsDownIfTheHardwareOrTheSessionSaysSo() {
        var activity = SystemPointerActivity()
        for held in [CGEventSourceStateID.hidSystemState, .combinedSessionState] {
            activity.keyState = { state, code in state == held && code == 13 }
            XCTAssertTrue(activity.isKeyDown(13))
            XCTAssertFalse(activity.isKeyDown(2))
        }
        XCTAssertTrue(NoPointerActivity().isKeyDown(13), "the default says still down")
    }

    func testOnlyTheSwitchedOnInputSourcesAreListed() {
        let real = SystemKeyboardLayouts()
        var asked: [Bool] = []
        real.createList = { _, includeAll in asked.append(includeAll); return [] }
        XCTAssertEqual(real.layouts(), [])
        XCTAssertEqual(asked, [false])
    }

    // MARK: - The key state and the history

    private final class HeldKeyboard: PointerActivityReading {
        var down = true
        var asked: [UInt16] = []
        func secondsSinceActivity() -> TimeInterval? { 100 }
        func isKeyDown(_ code: UInt16) -> Bool { asked.append(code); return down }
    }

    func testTheEngineAsksTheKeyboardAboutAKeyHeldLong() {
        for down in [true, false] {
            let held = HeldKeyboard()
            held.down = down
            var ran = false
            var environment = KeyEngine.Environment(mayWait: { true }, secureInputIsOn: { false }, now: { 4.1 })
            environment.pointerActivity = held
            environment.triggerSession = { KeyEngine.KeyTriggerSession(canFire: { _ in true }, fire: { _ in ran = true }) }
            let engine = KeyEngine(poster: FakeKeyPoster(), environment: environment)
            engine.configure([], modifierTaps: [ModifierTapWatcher(key: .leftShift, limit: 0.3, trigger: .modifierTap(key: .leftShift))])
            _ = engine.handle(.down(13, at: 1))
            _ = engine.handle(KeyEvent(code: 56, kind: .flagsChanged, flags: KeyFlags.flags(forModifierCode: 56)!, time: 4))
            _ = engine.handle(KeyEvent(code: 56, kind: .flagsChanged, flags: [], time: 4.1))
            XCTAssertEqual(ran, !down)
            XCTAssertEqual(held.asked, [13])
        }
    }

    func testTwoIgnoredSwitchesInOneTurnGiveOneNotice() {
        layouts.ignores = true
        let switcher = LayoutSwitcher(layouts)
        var later: [() -> Void] = []
        switcher.later = { later.append($0) }
        var notices = 0
        switcher.perform(.next) { _ in notices += 1 }
        switcher.perform(.next) { _ in notices += 1 }
        later.forEach { $0() }
        XCTAssertEqual(notices, 1)
    }

    /// No change notification here: the read-back alone must remember the switch.
    func testASwitchConfirmedLateIsRemembered() {
        layouts.late = true
        layouts.silent = true
        let switcher = LayoutSwitcher(layouts)
        var later: [() -> Void] = []
        switcher.later = { later.append($0) }
        switcher.watch(true)
        switcher.perform(.chosen(id: "test.two")) { XCTFail("\($0)") }
        XCTAssertNil(switcher.history.previous, "not confirmed yet")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        later.forEach { $0() }
        XCTAssertEqual(switcher.history.previous, "test.one")
    }

    // MARK: - The action

    private func switchRule(_ target: KeyboardLayoutTarget, name: String = "Rule") -> Rule {
        Rule(name: name, trigger: tapRule, actions: [.switchLayout(target: target)])
    }

    func testSecureInputSaysWhyNothingSwitched() {
        start()
        let next = Command.runActions(actions: [.switchLayout(target: .next)])
        secure.set(true)
        XCTAssertEqual(h.engine.execute(next, from: .ui), .ok)
        settle()
        XCTAssertEqual(layouts.selections, [])
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(notices.first?.contains("Secure Input"), true)
    }

    func testALateSwitchIsNotCalledAFailure() {
        start()
        layouts.late = true
        save(switchRule(.chosen(id: "test.two")))
        XCTAssertEqual(h.engine.execute(.runRule(name: "Rule"), from: .ui), .ok)
        settle()
        XCTAssertEqual(layouts.current, "test.two")
        XCTAssertEqual(notices, [])
    }

    func testPausedCommandsSayTheyFailed() {
        start()
        save(switchRule(.next))
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        for command in [Command.runRule(name: "Rule"), .runActions(actions: [.switchLayout(target: .next)])] {
            guard case .failed = h.engine.execute(command, from: .ui) else { XCTFail("\(command)"); continue }
        }
        settle()
        XCTAssertEqual(layouts.selections, [])
    }

    /// The rule fired just before: the switch waits for its turn on main, and by then Dexterity is paused or the Mac sleeps.
    func testNothingSwitchesIfPausedOrAsleepByItsTurn() {
        start()
        save(switchRule(.next))
        let center = NSWorkspace.shared.notificationCenter
        XCTAssertEqual(h.keyboard.context?.fire(tapRule), true)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        settle()
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(layouts.selections, [], "asleep")
        XCTAssertEqual(h.keyboard.context?.fire(tapRule), true)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        settle()
        XCTAssertEqual(layouts.selections, [], "paused")
        XCTAssertEqual(notices, [])
    }

    func testAGestureAndAClickDoNotPutTheRuleNameInTheStatus() {
        start()
        let tapped = Trigger.trackpadTap(fingers: 3), clicked = Trigger.trackpadClick(fingers: 3)
        save(Rule(name: "To Second Layout", trigger: tapped, actions: [.switchLayout(target: .next)]))
        save(Rule(name: "To Third Layout", trigger: clicked, actions: [.switchLayout(target: .next)], suppressClick: true))
        XCTAssertEqual(h.trackpad.context?.fire(tapped), true)
        settle()
        XCTAssertEqual(h.engine.status.lastEvent, tapped.title)
        XCTAssertEqual(h.trackpad.context?.clickDown(clicked, windows: ClickWindows(underPointer: 0, handling: 0), explain: false).plan,
                       .swallowed)
        settle()
        XCTAssertEqual(h.engine.status.lastEvent, clicked.title)
    }

    func testAnUnusableIdentifierGetsItsOwnMessage() {
        start()
        for id in ["", String(repeating: "a", count: 256)] {
            let actions: [Action] = [.switchLayout(target: .chosen(id: id))]
            for command in [Command.runActions(actions: actions),
                            .upsertRule(rule: Rule(name: "x", trigger: tapRule, actions: actions))] {
                guard case .failed(let message) = h.engine.execute(command, from: .ui) else { XCTFail(); continue }
                XCTAssertTrue(message.localizedCaseInsensitiveContains("identifier"), message)
            }
        }
    }

    /// #129: an up given back late must not finish a press the user began meanwhile.
    func testAnUpGivenBackLateDoesNotFinishAFreshPress() {
        let keys = startWithRealTap()
        keys.mouse.quiet = 100
        deliver(command(down: true), to: keys.tap)
        let late = command(down: false)
        late.setIntegerValueField(.eventSourceUserData, value: typingGivenBackMarker)
        deliver(late, to: keys.tap)
        settle()
        XCTAssertTrue(h.handler.take().isEmpty)
    }

    /// #129: a click another app's tap swallows before the session is only in the hardware's state.
    func testAClickOnlyTheHardwareSawIsActivity() {
        var activity = SystemPointerActivity()
        activity.buttonState = { _, _ in false }
        var recent: CGEventType?
        activity.secondsSince = { state, type in state == .hidSystemState && type == recent ? 0.1 : 50 }
        for type in [CGEventType.leftMouseDown, .rightMouseUp, .leftMouseDragged, .scrollWheel] {
            recent = type
            XCTAssertEqual(activity.secondsSinceActivity(), 0.1, "\(type.rawValue)")
        }
        activity.buttonState = { state, button in state == .hidSystemState && button == .left }
        XCTAssertEqual(activity.secondsSinceActivity(), 0)
    }
}
