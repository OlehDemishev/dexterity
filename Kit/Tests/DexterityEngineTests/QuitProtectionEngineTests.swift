import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// Protection from ⌘Q and ⌘W through the real key tap (installing nothing), the keyboard module and the engine (#112,
/// ADR-0060): the order in the tap, the keys the key engine types late, and every end. Events are made, handed to the tap's
/// callback and never posted; what Dexterity would post goes to a fake. Key codes: 12 Q, 13 W, 7 X, 48 Tab.
final class QuitProtectionEngineTests: XCTestCase {
    private let front = "test.front"
    private let q: UInt16 = 12, w: UInt16 = 13, tabKey: UInt16 = 48

    private var h: EngineHarness!
    private var tap: KeyEventTap!
    private var poster = FakeKeyPoster()
    private var replaced = FakeKeyPoster()
    private let secure = Atomic(false)
    private var module: KeyboardModule!
    private var inputMethods = FakeInputMethods()

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(recognizers: [any KeyRecognizer] = [], rules: [Rule] = []) {
        let secure = self.secure, replaced = self.replaced
        tap = KeyEventTap(installs: false)
        tap.replacementPoster = { _, events in replaced.post(events) }
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster, secureInputIsOn: { secure.value },
                                recognizers: { _ in recognizers })
        h = EngineHarness(keyboardModule: module, inputMethods: inputMethods, commandCharacter: { data, code in
            // A made-up layout in which q is at the ANSI place of X.
            data == Data([1]) ? (code == 7 ? "q" : code == 12 ? "x" : "") : ""
        })
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
        for old in h.engine.ruleFile.rules { _ = h.engine.execute(.deleteRule(id: old.id), from: .ui) }
        for rule in rules { XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok) }
    }

    private func save(_ settings: QuitProtectionSettings, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.saveQuitProtection(settings: settings), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
    }

    private let hold = QuitProtectionSettings(quit: .hold, close: .pressTwice, holdTime: 0.3, secondPressTime: 0.5)

    /// True: the tap let the event through.
    @discardableResult
    private func key(_ code: UInt16, _ down: Bool, _ flags: CGEventFlags = .maskCommand, repeated: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
        event.flags = flags
        if repeated { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        let type: CGEventType = down ? .keyDown : .keyUp
        return h.engine.inputThread.performSync { [tap] in tap!.handle(type: type, event: event) != nil }
    }

    private func modifiers(_ flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true)!
        event.type = .flagsChanged
        event.flags = flags
        h.engine.inputThread.performSync { [tap] in _ = tap!.handle(type: .flagsChanged, event: event) }
    }

    private func pass(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        h.engine.inputThread.performSync {}
    }

    private func waitForPost(file: StaticString = #filePath, line: UInt = #line) {
        let limit = Date().addingTimeInterval(3)
        while poster.events.isEmpty, Date() < limit { pass(0.01) }
        XCTAssertFalse(poster.events.isEmpty, "nothing was sent", file: file, line: line)
    }

    // MARK: - Off and on

    func testOffTheTapListensAndDoesExactlyAsBefore() {
        start()
        XCTAssertNil(tap.protection)
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: false))
        XCTAssertTrue(key(q, true))
        XCTAssertTrue(key(q, false))
        XCTAssertNil(h.store.loadModuleSettings(id: "keyboard").options[QuitProtectionSettings.optionKey])
    }

    func testOnItNeedsUpsAndModifiersAndOffAgainItDoesNot() {
        start()
        save(hold)
        XCTAssertNotNil(tap.protection)
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: true))
        save(QuitProtectionSettings())
        XCTAssertNil(tap.protection)
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: false))
    }

    func testItIsOnAfterTheNextStartWithTheLayoutsKeys() {
        start()
        save(hold)
        let root = h.root
        h.engine.stop()
        let next = KeyEventTap(installs: false)
        let again = EngineHarness(root: root, keyboardModule: KeyboardModule(tap: next, permissionsGranted: { true }),
                                  inputMethods: inputMethods, commandCharacter: { _, code in code == 7 ? "q" : code == 12 ? "x" : "" })
        h = again
        tap = next
        again.engine.start()
        again.engine.frontApp.bundleID.set(front)
        XCTAssertNotNil(next.protection)
        inputMethods.changed?(InputSource(composes: false, layout: Data([1])))
        XCTAssertFalse(key(7, true))
        XCTAssertFalse(key(7, false))
    }

    func testOnlyTheAppsWindowsMayReadOrChangeThem() {
        start()
        for command in [Command.getQuitProtection, .saveQuitProtection(settings: hold)] {
            guard case .denied = h.engine.execute(command, from: .url) else { return XCTFail("\(command) from a link") }
            guard case .denied = h.engine.execute(command, from: .http) else { return XCTFail("\(command) over http") }
        }
        XCTAssertEqual(Command.getQuitProtection.risk, .read)
        XCTAssertEqual(Command.saveQuitProtection(settings: hold).risk, .modify)
        XCTAssertNil(tap.protection)
    }

    // MARK: - Hold and press twice

    func testHoldSendsTheShortcutOnceAsDexteritys() {
        start()
        save(hold)
        XCTAssertFalse(key(q, true))
        XCTAssertFalse(key(q, true, repeated: true))
        waitForPost()
        pass()
        XCTAssertEqual(poster.codes, ["12d", "12u"])
        XCTAssertEqual(poster.events.map(\.flags), [.command, .command])
        XCTAssertFalse(key(q, true, repeated: true))
        XCTAssertFalse(key(q, false), "the rest of the press is kept back")
    }

    func testLettingGoEarlySendsNothing() {
        start()
        save(hold)
        XCTAssertFalse(key(q, true))
        XCTAssertFalse(key(q, false))
        XCTAssertFalse(key(q, true))
        modifiers([])
        pass()
        XCTAssertEqual(poster.codes, [])
        XCTAssertFalse(key(q, false, []))
    }

    func testAnotherKeyOrAnotherAppSendsNothing() {
        start()
        save(hold)
        XCTAssertFalse(key(q, true))
        XCTAssertTrue(key(tabKey, true))
        pass()
        XCTAssertFalse(key(q, false))
        XCTAssertFalse(key(q, true))
        h.engine.frontApp.activated("test.other")
        pass()
        XCTAssertEqual(poster.codes, [])
    }

    func testTheSecondPressGoesOn() {
        start()
        save(hold)
        XCTAssertFalse(key(w, true))
        XCTAssertFalse(key(w, false))
        XCTAssertTrue(key(w, true))
        XCTAssertFalse(key(w, true, repeated: true))
        XCTAssertTrue(key(w, false))
        XCTAssertEqual(poster.codes, [])
    }

    func testNotInDexteritysWindowsAnUnknownOrExcludedAppOrWhilePaused() {
        start()
        save(hold)
        h.engine.frontApp.bundleID.set(nil)
        XCTAssertTrue(key(q, true))
        XCTAssertTrue(key(q, false))
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertTrue(key(q, true))
        XCTAssertTrue(key(q, false))
        h.engine.frontApp.bundleID.set(front)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertTrue(key(q, true))
        XCTAssertTrue(key(q, false))
    }

    func testTheKeyIsTheOneThatTypesTheLetterInTheLayout() {
        start()
        save(hold)
        h.engine.inputThread.performSync {}
        inputMethods.changed?(InputSource(composes: false, layout: Data([1])))
        XCTAssertTrue(key(q, true), "the ANSI place types x here")
        XCTAssertTrue(key(q, false))
        XCTAssertFalse(key(7, true))
        XCTAssertFalse(key(7, false))
    }

    // MARK: - The order in the tap

    func testARuleOnTheSameKeysWinsAndOneThatCannotRunDoesNot() {
        let rule = Rule(name: "Mine", trigger: .keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.cmd])), actions: [.hideFrontApp])
        start(rules: [rule])
        save(hold)
        XCTAssertFalse(key(q, true))
        XCTAssertTrue(key(q, false), "the rule took the down, the up goes on as ever")
        pass()
        XCTAssertEqual(poster.codes, [])
        h.drainActions()
        XCTAssertEqual(h.handler.performed, [.hideFrontApp])
        XCTAssertEqual(h.engine.execute(.setRuleEnabled(id: rule.id, enabled: false), from: .ui), .ok)
        XCTAssertFalse(key(q, true))
        waitForPost()
        XCTAssertEqual(h.handler.performed, [.hideFrontApp])
    }

    // MARK: - Keys the key engine types late

    private func waitsOnQ() -> KeyTest.Scripted {
        KeyTest.Scripted(id: "waits-on-q", maxWait: 0.1) { window in
            window.first?.code == 12 && window.first?.isDown == true && window.count == 1 ? .maybe : .no
        }
    }

    func testAKeyTheKeyEngineTypesAtItsTimeMeetsTheProtection() {
        start(recognizers: [waitsOnQ()])
        save(hold)
        XCTAssertFalse(key(q, true), "waits for the key engine")
        waitForPost()
        pass()
        XCTAssertEqual(poster.codes, ["12d", "12u"], "once: the held shortcut, not the key as it waited")
        XCTAssertFalse(key(q, false))
    }

    func testAKeyTheKeyEngineTypesWithTheNextOneMeetsTheProtection() {
        start(recognizers: [waitsOnQ()])
        save(hold)
        XCTAssertFalse(key(q, true))
        XCTAssertFalse(key(tabKey, true), "replaced: the waiting key and this one")
        XCTAssertEqual(replaced.codes, ["48d"])
        pass()
        XCTAssertEqual(poster.codes, [])
    }

    func testAQuickCommandQThroughTheKeyEngineSendsNothing() {
        start(recognizers: [waitsOnQ()])
        save(hold)
        XCTAssertFalse(key(q, true))
        XCTAssertFalse(key(q, false))
        pass()
        XCTAssertEqual(replaced.codes + poster.codes, [])
    }

    func testCommandLetGoWhileTheKeyStillWaitedEndsIt() {
        start(recognizers: [waitsOnQ()])
        save(hold)
        XCTAssertFalse(key(q, true))
        modifiers([])
        pass()
        XCTAssertEqual(replaced.codes + poster.codes, ["55u"], "⌘ goes up; it was up before the late ⌘Q was typed, so no ⌘Q")
        XCTAssertFalse(key(q, false), "the press was kept back, so its up is")
    }

    func testTheLayoutsKeysAreKnownWhenTheModuleIsSwitchedOnLater() {
        start()
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        save(hold)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        guard let changed = inputMethods.changed else { return XCTFail("the layout is not watched") }
        changed(InputSource(composes: false, layout: Data([1])))
        XCTAssertFalse(key(7, true), "the key that types q")
        XCTAssertFalse(key(7, false))
        XCTAssertTrue(key(q, true), "types x in this layout")
        XCTAssertTrue(key(q, false))
    }

    func testAnotherProgramsEventsAndARulesKeysAreNeverKeptBack() {
        start()
        save(hold)
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: true)!
        event.flags = .maskCommand
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        XCTAssertTrue(h.engine.inputThread.performSync { [tap] in tap!.handle(type: .keyDown, event: event) != nil })
    }

    // MARK: - Every end

    /// A hold under way, then `ending`: nothing is sent, and the up goes on as typed.
    private func assertEnds(_ what: String, _ ending: () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        start()
        save(hold)
        XCTAssertFalse(key(q, true), what, file: file, line: line)
        ending()
        pass()
        XCTAssertEqual(poster.codes, [], "\(what): nothing sent", file: file, line: line)
    }

    private func assertUpGoesOn(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(key(q, false), "\(what): the up goes on", file: file, line: line)
    }

    func testPauseEndsIt() {
        assertEnds("Pause") { _ = h.engine.execute(.setPaused(paused: true), from: .ui) }
        XCTAssertFalse(key(q, true, repeated: true), "the held key does not repeat into the app")
        assertUpGoesOn("Pause")
    }

    func testSleepEndsIt() {
        assertEnds("sleep") { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil) }
        assertUpGoesOn("sleep")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
    }

    func testSecureInputEndsIt() {
        assertEnds("Secure Input") { secure.set(true) }
        assertUpGoesOn("Secure Input")
    }

    func testADisabledTapEndsIt() {
        assertEnds("disabled tap") {
            let event = CGEvent(source: nil)!
            h.engine.inputThread.performSync { [tap] in _ = tap!.handle(type: .tapDisabledByTimeout, event: event) }
        }
        assertUpGoesOn("disabled tap")
    }

    func testATriggerRecordingEndsIt() {
        assertEnds("recording") {
            XCTAssertEqual(h.engine.execute(.startTriggerRecording, from: .ui), .ok)
            h.engine.inputThread.performSync {}
        }
        assertUpGoesOn("recording")
    }

    func testChangedSettingsEndIt() {
        assertEnds("changed settings") {
            var changed = hold
            changed.holdTime = 1
            save(changed)
        }
        XCTAssertFalse(key(q, true, repeated: true), "carried over the restart")
        assertUpGoesOn("changed settings")
    }

    func testSwitchingTheModuleOffEndsIt() {
        assertEnds("module off") {
            XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        }
        XCTAssertNil(tap.protection)
    }

    func testQuitEndsIt() {
        assertEnds("Quit") { h.engine.stop() }
        XCTAssertNil(tap.protection)
    }
}

/// The tap alone: what the protection keeps back never reaches the abbreviations' matcher, what goes on reaches it once.
final class QuitProtectionTypingTapTests: XCTestCase {
    private final class Sink: TypedKeySink {
        var seen: [Int64] = []
        func takes(_ event: CGEvent) -> Bool { false }
        func goingOn(_ event: CGEvent) -> Bool {
            seen.append(event.getIntegerValueField(.keyboardEventKeycode))
            return true
        }
        func wake(post: (CGEvent) -> Void, replay: (CGEvent) -> Void) {}
        func tapFailed() {}
    }

    private final class KeepsQ: KeyProtecting {
        var asked = 0
        func saw(_ event: KeyEvent) {}
        func keepsBack(_ event: KeyEvent) -> Bool {
            asked += 1
            return event.code == 12
        }
    }

    func testKeptKeysNeverReachTheMatcher() {
        let tap = KeyEventTap(installs: false), sink = Sink(), protection = KeepsQ()
        tap.typing = sink
        tap.protection = protection
        for (code, down) in [(12, true), (12, false), (0, true), (0, false)] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
            _ = tap.handle(type: down ? .keyDown : .keyUp, event: event)
        }
        XCTAssertEqual(sink.seen, [0, 0])
        XCTAssertEqual(protection.asked, 4, "each event asked once")
    }

    /// Privacy (ADR-0060 point 7): the protection's files write nothing to any log.
    func testTheProtectionsFilesDoNotLog() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for path in ["Kit/Sources/DexterityCore/Keyboard/QuitProtection.swift", "Kit/Sources/DexterityEngine/Input/KeyProtection.swift",
                     "App/Sources/QuitHint.swift", "App/Sources/QuitProtectionModel.swift", "App/Sources/QuitProtectionViews.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            for word in ["dexLog", "print(", "NSLog", "os_log", "Logger("] {
                XCTAssertFalse(text.contains(word), "\(path) has \(word)")
            }
        }
    }
}
