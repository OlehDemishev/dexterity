import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// A Mac that only writes down what a macro would have posted.
final class FakeMacroSystem: MacroSystem {
    enum Posted: Equatable {
        case key(String)
        case click(MouseKeyButton, CGPoint, Int)
    }
    private let lock = NSLock()
    private var log: [Posted] = []
    private var downs = 0
    private var lastClick: Date?
    private var settings = Settings()
    struct Settings {
        var window: CGPoint? = CGPoint(x: 100, y: 200)
        var pointer: CGPoint? = CGPoint(x: 5, y: 6)
        var canPost = true
        var onWindow: (() -> Void)?
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
    func set(_ change: (inout Settings) -> Void) { locked { change(&settings) } }
    var posted: [Posted] { locked { log } }
    var keys: [String] { posted.compactMap { if case .key(let key) = $0 { return key } else { return nil } } }
    /// A click of the user's.
    func userClicks() { locked { downs += 1; lastClick = Date() } }

    func press(_ combo: KeyCombo) -> Bool {
        locked {
            guard settings.canPost else { return false }
            log.append(.key(combo.key))
            return true
        }
    }
    func click(_ button: MouseKeyButton, at point: CGPoint, count: Int) -> Int {
        locked {
            guard settings.canPost else { return 0 }
            log.append(.click(button, point, count))
            downs += count
            lastClick = Date()
            return count
        }
    }
    func pointer() -> CGPoint? { locked { settings.pointer } }
    func screens() -> [CGRect] { [CGRect(x: 0, y: 0, width: 1000, height: 800)] }
    func windowOrigin(bundleID: String) -> CGPoint? {
        locked { settings.onWindow }?()
        return locked { settings.window }
    }
    func clickCount() -> Int { locked { downs } }
    func secondsSinceClick() -> TimeInterval { locked { lastClick.map { Date().timeIntervalSince($0) } ?? 1000 } }
}

/// A keyboard module that says whether a macro may begin.
final class FakeMacroKeyboard: FakeModule, KeyTapModule {
    var tapActive = true
    var begins = true
    init() { super.init(id: "keyboard") }
    func beginMacro() -> Bool { begins }
}

/// The action "Play macro" in the engine (#114, ADR-0061): the one door, and every way it stops. Fakes only: the real
/// keyboard module with a tap that is never installed, a made-up Mac that posts nothing.
final class MacroEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let system = FakeMacroSystem()
    private let tap = KeyEventTap(installs: false)
    private let secure = Atomic(false)
    private var shown: [String] = []
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")
    private let front = "test.front"

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private static func key(_ key: String, app: String? = nil) -> MacroStep { .key(combo: KeyCombo(key: key, modifiers: []), app: app) }
    /// A key, then a long pause, then another: stopped in the pause, the second never goes out.
    private let slow = Macro(steps: [MacroEngineTests.key("a"), .pause(seconds: 30), MacroEngineTests.key("b")])
    private var trigger: Trigger { .keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.ctrl])) }

    private func start(_ macro: Macro, then rest: [Action] = [], extra: [Rule] = [], approved: Bool = true,
                       keyboard: DexterityModule? = nil) throws {
        let rule = Rule(name: "Macro", trigger: trigger, actions: [.playMacro(macro: macro)] + rest)
        let rules = [rule] + extra
        let module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: FakeKeyPoster(),
                                    secureInputIsOn: { [secure] in secure.value })
        h = EngineHarness(keyboardModule: keyboard ?? module,
                          ruleApprovals: InMemoryRuleApprovalStore(approved: approved ? Set(rules.map(\.fingerprint)) : []),
                          secureInput: { [secure] in secure.value }, macroSystem: system,
                          macroTiming: MacroRunner.Timing(gap: 0.002, appWait: 0.1, poll: 0.002))
        let data = try JSONEncoder().encode(RuleFile(profile: "default", rules: rules))
        try data.write(to: h.store.ruleFileURL("default"), options: .atomic)
        engine.onShowHUD = { [unowned self] in shown.append($0) }
        engine.start()
        engine.frontApp.bundleID.set(front)
    }

    private func press(_ type: CGEventType, code: CGKeyCode, flags: CGEventFlags = [], repeated: Bool = false, marked: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type != .keyUp)!
        event.type = type
        event.flags = flags
        if repeated { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        if marked { event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker) }
        return engine.inputThread.performSync { [tap] in tap.handle(type: type, event: event) == nil }
    }

    /// ⌃M, as the user presses it.
    @discardableResult
    private func fire() -> Bool { press(.keyDown, code: CGKeyCode(KeyCodes.code(for: "m")!), flags: .maskControl) }

    private func pump(_ seconds: TimeInterval = 0.05) {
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

    /// Fired, the first key out, the player in its pause.
    private func startSlow(_ rest: [Action] = [], extra: [Rule] = []) throws {
        try start(slow, then: rest, extra: extra)
        XCTAssertTrue(fire())
        wait(until: "the first step") { system.keys == ["a"] }
    }

    private func assertStopped(_ reason: MacroStop, file: StaticString = #filePath, line: UInt = #line) {
        wait(until: "it stops") { !engine.macros.isPlaying }
        pump()
        XCTAssertEqual(system.keys, ["a"], "nothing is posted after a stop", file: file, line: line)
        XCTAssertEqual(shown, reason.message.map { [$0] } ?? [], file: file, line: line)
        XCTAssertFalse(h.handler.performed.contains(.hideFrontApp), "the rest of the rule is dropped", file: file, line: line)
        XCTAssertFalse(engine.inputThread.performSync { [tap] in tap.watchesModifiers }, file: file, line: line)
    }

    // MARK: - Playing

    func testItPlaysAllStepsAndThenTheRestOfTheRule() throws {
        let macro = Macro(steps: [Self.key("a"), .click(MacroClick(x: 1, y: 2, count: 2)), Self.key("b")])
        try start(macro, then: [.hideFrontApp])
        let done = h.handler.expectation(for: .hideFrontApp, in: self)
        XCTAssertTrue(fire())
        wait(for: [done], timeout: 10)
        XCTAssertEqual(system.posted, [.key("a"), .click(.left, CGPoint(x: 101, y: 202), 2), .key("b")])
        XCTAssertEqual(shown, [])
    }

    func testClicksArePlacedFromTheScreenOrWherThePointerWasAtTheStart() throws {
        for (origin, point) in [(MacroOrigin.screen, CGPoint(x: 1, y: 2)), (.pointer, CGPoint(x: 6, y: 8))] {
            try start(Macro(steps: [.click(MacroClick(x: 1, y: 2))], origin: origin))
            let before = system.posted.count
            XCTAssertTrue(fire())
            wait(until: "the click") { system.posted.count > before }
            XCTAssertEqual(system.posted.last, .click(.left, point, 1))
            h.tearDown()
        }
    }

    func testAnotherRulesActionsAreNotHeldBackByAMacro() throws {
        let other = Rule(name: "Other", trigger: .keyboardShortcut(combo: KeyCombo(key: "h", modifiers: [.ctrl])), actions: [.quitFrontApp])
        try startSlow(extra: [other])
        let done = h.handler.expectation(for: .quitFrontApp, in: self)
        XCTAssertEqual(engine.execute(.runRule(name: "Other"), from: .ui), .ok)
        wait(for: [done], timeout: 5)
        XCTAssertTrue(engine.macros.isPlaying)
    }

    func testOneAtATimeAndTheStatusSaysSoWithoutTheRulesName() throws {
        try startSlow()
        engine.runActions([.playMacro(macro: Macro(steps: [Self.key("z")]))])
        wait(until: "the status") { engine.status.lastEvent == "A macro is already playing, so nothing was started." }
        XCTAssertEqual(system.keys, ["a"])
        XCTAssertTrue(engine.macros.isPlaying)
    }

    func testOnlyAnApprovedSavedRulePlaysAndNeverACommandsOwnActions() throws {
        try start(Macro(steps: [Self.key("a")]), approved: false)
        XCTAssertFalse(fire(), "a waiting rule takes no key")
        XCTAssertNotEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        let direct = engine.execute(.runActions(actions: [.playMacro(macro: Macro(steps: [Self.key("a")]))]), from: .ui)
        XCTAssertNotEqual(direct, .ok)
        pump()
        XCTAssertEqual(system.posted, [])
    }

    // MARK: - Every way it stops

    func testAKeyOfTheUsersStopsIt() throws {
        try startSlow([.hideFrontApp])
        _ = press(.keyDown, code: 7)
        assertStopped(.userInput)
    }

    func testAModifierGoingDownStopsIt() throws {
        try startSlow([.hideFrontApp])
        XCTAssertTrue(engine.inputThread.performSync { [tap] in tap.watchesModifiers })
        _ = press(.flagsChanged, code: 56, flags: CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x2))
        assertStopped(.userInput)
    }

    func testRepeatsUpsModifierUpsAndDexteritysOwnKeysDoNotStopIt() throws {
        try startSlow()
        _ = press(.keyDown, code: CGKeyCode(KeyCodes.code(for: "m")!), flags: .maskControl, repeated: true)
        _ = press(.keyUp, code: CGKeyCode(KeyCodes.code(for: "m")!), flags: .maskControl)
        _ = press(.flagsChanged, code: 59, flags: [])
        _ = press(.keyDown, code: 7, marked: true)
        _ = press(.keyUp, code: 7, marked: true)
        pump()
        XCTAssertTrue(engine.macros.isPlaying)
        XCTAssertEqual(shown, [])
    }

    func testAClickOfTheUsersStopsIt() throws {
        try startSlow([.hideFrontApp])
        system.userClicks()
        assertStopped(.userInput)
    }

    /// Such a click never reaches macOS's count: the engine has to say it itself.
    func testAClickThatARuleKeepsBackStopsIt() throws {
        let click = Rule(name: "Click", trigger: .trackpadClick(fingers: 3), actions: [.quitFrontApp], suppressClick: true)
        try startSlow([.hideFrontApp], extra: [click])
        let decision = engine.inputThread.performSync { [h] in
            h!.trackpad.context?.clickDown(click.trigger, windows: ClickWindows(underPointer: 0, handling: 0), explain: false)
        }
        XCTAssertEqual(decision?.plan, .swallowed)
        assertStopped(.userInput)
    }

    /// Its own click comes before the start, so it does not keep the macro from playing.
    func testAMacroRunByAClickThatIsKeptBackPlays() throws {
        let click = Rule(name: "Click", trigger: .trackpadClick(fingers: 3), actions: [.playMacro(macro: Macro(steps: [Self.key("c")]))],
                         suppressClick: true)
        try start(slow, extra: [click])
        _ = engine.inputThread.performSync { [h] in
            h!.trackpad.context?.clickDown(click.trigger, windows: ClickWindows(underPointer: 0, handling: 0), explain: false)
        }
        wait(until: "the macro of the click") { system.keys == ["c"] }
        pump()
        XCTAssertEqual(shown, [])
    }

    func testPauseStopsIt() throws {
        try startSlow([.hideFrontApp])
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        assertStopped(.paused)
    }

    func testSleepStopsIt() throws {
        try startSlow([.hideFrontApp])
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        assertStopped(.asleep)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
    }

    func testSecureInputStopsItAndKeepsOneFromStarting() throws {
        try startSlow([.hideFrontApp])
        secure.set(true)
        assertStopped(.secureInput)
        shown = []
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "told") { shown == [MacroStop.secureInput.message!] }
        XCTAssertEqual(system.keys, ["a"])
    }

    func testTheKeyboardModuleStoppingStopsIt() throws {
        try startSlow([.hideFrontApp])
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        assertStopped(.keyboardStopped)
        shown = []
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "told") { shown == [MacroStop.keyboardStopped.message!] }
    }

    func testADisabledTapStopsIt() throws {
        try startSlow([.hideFrontApp])
        _ = engine.inputThread.performSync { [tap] in tap.handle(type: .tapDisabledByTimeout, event: CGEvent(source: nil)!) }
        assertStopped(.keyboardStopped)
    }

    func testASaveOrReloadStopsIt() throws {
        try startSlow([.hideFrontApp])
        let rule = Rule(name: "New", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])
        XCTAssertEqual(engine.execute(.upsertRule(rule: rule, basedOn: nil), from: .ui), .ok)
        assertStopped(.rulesChanged)
    }

    func testATriggerRecordingStopsIt() throws {
        try startSlow([.hideFrontApp])
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        assertStopped(.recording)
    }

    func testAShapeRecordingStopsIt() throws {
        try startSlow([.hideFrontApp])
        _ = engine.execute(.startShapeRecording, from: .ui)
        assertStopped(.recording)
    }

    func testTheCleaningLockStopsIt() throws {
        try startSlow([.hideFrontApp])
        engine.onCleaningScreen = { _ in true }
        _ = engine.execute(.startCleaningLock, from: .ui)
        wait(until: "it stops") { !engine.macros.isPlaying }
        XCTAssertEqual(system.keys, ["a"])
    }

    func testDexteritysOwnWindowInFrontStopsIt() throws {
        try startSlow([.hideFrontApp])
        engine.frontApp.bundleID.set(try XCTUnwrap(Bundle.main.bundleIdentifier))
        assertStopped(.ownWindow)
    }

    func testQuitStopsItWithoutWaitingForThePauseAndSaysNothing() throws {
        try startSlow([.hideFrontApp])
        let started = Date()
        engine.stop()
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        assertStopped(.quit)
    }

    func testAMissingPermissionStopsIt() throws {
        try startSlow([.hideFrontApp])
        h.permissions.trusted = false
        assertStopped(.noPermission)
    }

    func testAnotherAppThanTheStepsStopsItAfterAShortWait() throws {
        try start(Macro(steps: [Self.key("a"), Self.key("b", app: "test.other")]), then: [.hideFrontApp])
        XCTAssertTrue(fire())
        wait(until: "the first step") { system.keys == ["a"] }
        assertStopped(.otherApp)
    }

    func testAStepWaitsForAnAppThatComes() throws {
        try start(Macro(steps: [Self.key("a"), .pause(seconds: 0.02), Self.key("b", app: "test.other")]))
        XCTAssertTrue(fire())
        wait(until: "the first step") { system.keys == ["a"] }
        engine.frontApp.bundleID.set("test.other")
        wait(until: "the second") { system.keys == ["a", "b"] }
    }

    func testNoWindowAPlaceOnNoScreenAndAFailedPostStopIt() throws {
        let click = Macro(steps: [Self.key("a"), .click(MacroClick(x: 1, y: 1)), Self.key("b")])
        for (reason, change) in [
            (MacroStop.noWindow, { (s: inout FakeMacroSystem.Settings) in s.window = nil }),
            (.offScreen, { s in s.window = CGPoint(x: 5000, y: 0) })
        ] {
            system.set { $0 = .init(); change(&$0) }
            shown = []
            let before = system.posted.count
            try start(click)
            XCTAssertTrue(fire())
            wait(until: "it stops") { shown == [reason.message!] }
            XCTAssertEqual(Array(system.posted.dropFirst(before)), [.key("a")])
            h.tearDown()
        }
        system.set { $0 = .init(); $0.canPost = false }
        shown = []
        try start(click)
        XCTAssertTrue(fire())
        wait(until: "it stops") { shown == [MacroStop.cannotPost.message!] }
    }

    func testAStopWhileTheWindowIsAskedPostsNoClick() throws {
        let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
        system.set { $0.onWindow = { asked.signal(); _ = answer.wait(timeout: .now() + 10) } }
        try start(Macro(steps: [.click(MacroClick(x: 1, y: 1))]))
        XCTAssertTrue(fire())
        pump()
        XCTAssertEqual(asked.wait(timeout: .now() + 5), .success)
        _ = press(.keyDown, code: 7)
        answer.signal()
        pump()
        XCTAssertEqual(system.posted, [])
        XCTAssertEqual(shown, [MacroStop.userInput.message!])
    }

    /// The place belongs to the window that was asked about, not to the app that came to the front meanwhile.
    func testAnotherAppInFrontWhileTheWindowIsAskedPostsNoClick() throws {
        try start(Macro(steps: [.click(MacroClick(x: 1, y: 1))]))
        system.set { $0.onWindow = { [engine] in engine.frontApp.bundleID.set("test.other") } }
        XCTAssertTrue(fire())
        wait(until: "it stops") { shown == [MacroStop.otherApp.message!] }
        XCTAssertEqual(system.posted, [])
    }

    func testAKeyRightAfterTheLastStepDropsTheRestOfTheRule() throws {
        try start(Macro(steps: [.click(MacroClick(x: 1, y: 1))]), then: [.hideFrontApp])
        var pressed = false
        system.set { [unowned self] settings in
            settings.onWindow = {
                // On main before the news that the macro got to its end.
                DispatchQueue.main.async {
                    while self.engine.macros.isPlaying { usleep(200) }
                    _ = self.press(.keyDown, code: 7)
                    pressed = true
                }
            }
        }
        XCTAssertTrue(fire())
        wait(until: "the key") { pressed }
        pump()
        XCTAssertEqual(system.posted.count, 1)
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        XCTAssertFalse(h.handler.performed.contains(.hideFrontApp))
    }

    /// Paused and resumed before the start: it does not play, and what is said is what happened.
    func testAStopBeforeTheStartSaysWhichOneItWas() throws {
        try start(Macro(steps: [Self.key("a")]))
        XCTAssertTrue(fire())
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        pump()
        XCTAssertEqual(system.posted, [])
        XCTAssertEqual(shown, [MacroStop.paused.message!])
    }

    func testAKeyBetweenTheDecisionAndTheStartKeepsItFromStarting() throws {
        try start(Macro(steps: [Self.key("a")]))
        // Both before main gets to the start.
        XCTAssertTrue(fire())
        _ = press(.keyDown, code: 7)
        pump()
        XCTAssertEqual(system.posted, [])
        XCTAssertEqual(shown, [MacroStop.userInput.message!])
    }

    // MARK: - What a macro posts goes past everything of Dexterity's

    /// The events `SystemMacroSystem` would post, collected instead.
    private func events(_ body: (SystemMacroSystem) -> Void) -> [CGEvent] {
        let real = SystemMacroSystem()
        var events: [CGEvent] = []
        real.post = { events.append($0) }
        body(real)
        return events
    }

    func testAPostedKeyStartsNoRuleAndTripsNeitherProtectionNorTheUsersStop() throws {
        let other = Rule(name: "Q", trigger: .keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.cmd])), actions: [.quitFrontApp])
        try startSlow(extra: [other])
        XCTAssertEqual(engine.execute(.saveQuitProtection(settings: QuitProtectionSettings(quit: .hold, close: .hold)), from: .ui), .ok)
        wait(until: "the save stopped it") { !engine.macros.isPlaying }
        engine.frontApp.bundleID.set(front)
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "again") { system.keys.count == 2 }
        let posted = events { _ = $0.press(KeyCombo(key: "q", modifiers: [.cmd])) }
        XCTAssertEqual(posted.map(\.type), [.keyDown, .keyUp])
        for event in posted {
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), syntheticEventMarker)
            XCTAssertTrue(event.flags.contains(.maskCommand))
            XCTAssertFalse(event.flags.contains(.maskControl), "not what the user happens to hold")
            XCTAssertFalse(engine.inputThread.performSync { [tap] in tap.handle(type: event.type, event: event) == nil })
        }
        pump()
        XCTAssertFalse(h.handler.performed.contains(.quitFrontApp))
        XCTAssertTrue(engine.macros.isPlaying)
    }

    func testAPostedClickIsMarkedSoNoClickRuleSeesItAndCarriesNoModifier() {
        let posted = events { XCTAssertEqual($0.click(.left, at: CGPoint(x: 3, y: 4), count: 2), 2) }
        XCTAssertEqual(posted.map(\.type), [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
        XCTAssertEqual(posted.dropFirst().map { $0.getIntegerValueField(.mouseEventClickState) }, [1, 1, 2, 2])
        for event in posted {
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), syntheticEventMarker)
            XCTAssertEqual(event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]), [])
            if event.type != .mouseMoved { XCTAssertEqual(MouseEventTap.mouseEvent(type: event.type, event: event)?.synthetic, true) }
        }
    }

    // MARK: - What is under way when one starts

    func testALeaderModeThatIsOnEndsWhenAMacroStarts() throws {
        let leader = Rule(name: "Leader", trigger: .sequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"]),
                          actions: [.quitFrontApp])
        try start(Macro(steps: [Self.key("a")]), extra: [leader])
        XCTAssertTrue(press(.keyDown, code: 105), "the leader is taken")
        _ = press(.keyUp, code: 105)
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "played") { system.keys == ["a"] }
        XCTAssertFalse(press(.keyDown, code: 37), "the mode is over: l is typed")
        pump()
        XCTAssertFalse(h.handler.performed.contains(.quitFrontApp))
    }

    func testAMacroDoesNotStartWhileASnippetIsBeingInserted() throws {
        let keyboard = FakeMacroKeyboard()
        keyboard.begins = false
        try start(Macro(steps: [Self.key("a")]), keyboard: keyboard)
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "told") { shown == [MacroStop.snippet.message!] }
        XCTAssertEqual(system.posted, [])
        XCTAssertFalse(engine.macros.isPlaying)
    }

    func testAMacroDoesNotStartWhileASlideGoesOnAndASlideStopsOne() throws {
        let slide = Trigger.trackpadSlide(fingers: 4, axis: .horizontal)
        let volume = Rule(name: "Volume", trigger: slide, actions: [.adjustLevel(level: .volume)])
        try start(slow, extra: [volume])
        let context = try XCTUnwrap(h.trackpad.context)
        XCTAssertTrue(context.beginContinuous(slide, device: 1))
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "told") { shown == [MacroStop.slide.message!] }
        XCTAssertEqual(system.posted, [])
        engine.slider.endAll()
        shown = []
        XCTAssertEqual(engine.execute(.runRule(name: "Macro"), from: .ui), .ok)
        wait(until: "playing") { system.keys == ["a"] }
        XCTAssertTrue(context.beginContinuous(slide, device: 1))
        assertStopped(.userInput)
        engine.slider.endAll()
    }

    // MARK: - Privacy

    func testTheFilesDoNotLog() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Macro/Macro.swift", "Sources/DexterityCore/Macro/MacroPlayer.swift",
                     "Sources/DexterityEngine/Actions/MacroRunner.swift", "Sources/DexterityEngine/System/MacroSystem.swift"] {
            let text = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "print(", "NSLog", "Logger(", "os_log"] { XCTAssertFalse(text.contains(word), "\(file): \(word)") }
        }
    }
}
