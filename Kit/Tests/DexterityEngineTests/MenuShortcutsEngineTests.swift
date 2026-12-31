import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// The module "Menu shortcuts" (#113, ADR-0057) on the engine with a made-up reader, timer, mouse and app. No real app is asked
/// for its menus and no key is pressed.
final class MenuShortcutsEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var tap: ArmedFakeKeyTap!
    private let reader = FakeMenuReader()
    private let timer = FakeMenuTimer()
    private let pointer = FakePointerActivity()
    private let secure = Atomic(false)
    private let clock = Atomic<TimeInterval>(100)
    private var front = MenuApp(pid: 4242, bundleID: "test.editor", name: "Secret Editor")
    private var module: MenuShortcutsModule!
    private var panels: [MenuPanelState] = []
    private var notices: [String] = []

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(on: Bool = true, settings: MenuShortcutsSettings? = nil) {
        let clock = self.clock, secure = self.secure
        var system = MenuShortcutsSystem()
        system.reader = reader
        system.timer = timer
        timer.clock = { clock.value }
        system.pointer = pointer
        system.now = { clock.value }
        system.secureInputIsOn = { secure.value }
        system.frontApp = { [weak self] in self?.front }
        module = MenuShortcutsModule(system: system)
        tap = ArmedFakeKeyTap()
        let keyboard = KeyboardModule(tap: tap, permissionsGranted: { true })
        h = EngineHarness(keyboardModule: keyboard, secureInput: { secure.value }, menuShortcutsModule: module)
        h.engine.onShowHUD = { [weak self] in self?.notices.append($0) }
        h.engine.onMenuShortcuts = { [weak self] in self?.panels.append($0) }
        h.engine.start()
        h.engine.frontApp.activated("test.editor")
        if on { turn(on: true) }
        if let settings { XCTAssertEqual(h.engine.execute(.saveMenuShortcutsSettings(settings: settings), from: .ui), .ok) }
        panels = []
    }

    private func turn(on: Bool) {
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "menushortcuts", enabled: on), from: .ui), .ok)
    }

    private func turnMain() {
        let done = expectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    private func command(_ down: Bool) {
        tap.show(KeyEvent(code: 55, kind: .flagsChanged, flags: down ? KeyFlags.flags(forModifierCode: 55)! : [], time: clock.value))
        turnMain()
    }

    /// The clock moves on and the timer runs out when it is due, as often as it is due.
    private func pass(_ seconds: TimeInterval) {
        let end = clock.value + seconds
        while let due = timer.due, due <= end {
            clock.set(max(clock.value, due))
            timer.fire()
            turnMain()
        }
        clock.set(end)
        turnMain()
    }

    private var list: MenuShortcutList {
        MenuShortcutList(menus: [MenuShortcutSection(title: "Secret Menu", rows: [MenuShortcutRow(title: "Secret Item", keys: "⌘K")])])
    }

    private var opened: [MenuPanelContent] {
        panels.compactMap { if case .open(let content) = $0 { return content } else { return nil } }
    }

    private var isShown: Bool {
        if case .open? = panels.last { return true }
        return false
    }

    /// Holds Command until the list is on screen.
    private func hold() {
        command(true)
        pass(0.6)
        reader.answer(list)
        turnMain()
        pass(0.5)
        XCTAssertTrue(isShown, "the list is on screen")
    }

    private func assertClosed(_ why: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(panels.last, .closed, why, file: file, line: line)
        XCTAssertFalse(module.controller.isOpen, why, file: file, line: line)
        XCTAssertFalse(module.controller.holdsList, "nothing is kept: \(why)", file: file, line: line)
        XCTAssertNil(timer.due, "no timer: \(why)", file: file, line: line)
    }

    // MARK: - Off and on

    func testOffUntilSwitchedOnAndThenItObservesAndReadsNothing() {
        start(on: false)
        XCTAssertNil(tap.observer)
        command(true)
        pass(5)
        XCTAssertEqual(reader.reads, 0)
        turn(on: true)
        XCTAssertNotNil(tap.observer)
        turn(on: false)
        XCTAssertNil(tap.observer)
    }

    func testHoldingCommandShowsTheFrontAppsList() {
        start()
        command(true)
        pass(0.4)
        XCTAssertEqual(reader.reads, 0, "not before half of the hold")
        pass(0.2)
        XCTAssertEqual(reader.reads, 1)
        XCTAssertEqual(reader.pid, 4242)
        XCTAssertEqual(reader.appleMenu, false)
        reader.answer(list)
        turnMain()
        XCTAssertEqual(panels, [], "not before the hold is over")
        pass(0.5)
        XCTAssertEqual(opened, [MenuPanelContent(appName: "Secret Editor", list: list)])
        command(false)
        assertClosed("Command let go")
    }

    func testAnAnswerThatComesAfterTheHoldShowsThen() {
        start()
        command(true)
        pass(1.2)
        XCTAssertEqual(panels, [])
        reader.answer(list)
        turnMain()
        XCTAssertEqual(opened.count, 1)
    }

    func testAHungAppShowsNothingAndALateAnswerIsDropped() {
        start()
        command(true)
        pass(2)
        XCTAssertEqual(panels, [])
        command(false)
        XCTAssertEqual(reader.cancels, 1, "the reading is stopped")
        reader.answer(list)
        turnMain()
        XCTAssertEqual(panels, [], "a late answer")
        XCTAssertFalse(module.controller.holdsList)
    }

    func testAnAnswerOfTheReadingBeforeIsDropped() {
        start()
        command(true)
        pass(0.6)
        let first = reader.done
        command(false)
        command(true)
        pass(0.6)
        first?(MenuShortcutList(menus: [MenuShortcutSection(title: "Old", rows: [MenuShortcutRow(title: "Old", keys: "⌘O")])]))
        turnMain()
        pass(0.5)
        XCTAssertEqual(panels, [])
        reader.answer(list)
        turnMain()
        XCTAssertEqual(opened.map(\.list), [list])
    }

    func testAnAppWithNoMenusEndsTheHoldAndTheActionStillAnswers() {
        start()
        command(true)
        pass(0.6)
        reader.answer(MenuShortcutList())
        turnMain()
        XCTAssertNil(timer.due, "nothing is watched for a list that will not come")
        pass(1)
        XCTAssertFalse(module.controller.isOpen)
        module.controller.action()
        XCTAssertEqual(reader.reads, 2, "the action closed a list nobody saw")
    }

    func testAnAnswerFromBeforeTheModuleWasSwitchedOffIsDropped() {
        start()
        command(true)
        pass(1.2)
        let late = reader.done
        turn(on: false)
        turn(on: true)
        command(false)
        command(true)
        pass(1.2)
        late?(list)
        turnMain()
        XCTAssertEqual(opened, [], "an answer of the run before was shown")
    }

    func testNothingRunsAfterStopping() {
        start()
        command(true)
        XCTAssertNotNil(timer.due)
        turn(on: false)
        XCTAssertNil(timer.due)
        module.controller.saw(KeyEvent(code: 55, kind: .flagsChanged, flags: KeyFlags.flags(forModifierCode: 55)!, time: clock.value))
        XCTAssertNil(timer.due)
    }

    func testAClosingThatComesLateToMainDoesNotStopTheNextReading() {
        start()
        hold()
        // Command goes up on the input thread; before main hears of it, a rule opens the list anew.
        let up = KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: clock.value)
        let seen = DispatchSemaphore(value: 0)
        let tap = self.tap!
        Thread { tap.show(up); seen.signal() }.start()
        XCTAssertEqual(seen.wait(timeout: .now() + 5), .success)
        module.controller.action()
        XCTAssertEqual(reader.reads, 2)
        let cancels = reader.cancels
        turnMain()
        XCTAssertEqual(reader.cancels, cancels, "the new reading was stopped by the old closing")
        reader.answer(list)
        turnMain()
        XCTAssertTrue(isShown)
    }

    func testTwoThousandItems() {
        start()
        command(true)
        pass(1)
        let rows = (0..<2000).map { MenuShortcutRow(title: "Item \($0)", keys: "⌘K") }
        reader.answer(MenuShortcutList(menus: [MenuShortcutSection(title: "Big", rows: rows)]))
        turnMain()
        XCTAssertEqual(opened.first?.list.menus.first?.rows.count, 2000)
    }

    func testTheSettingsReachTheHoldAndTheReader() {
        start(settings: MenuShortcutsSettings(holdSeconds: 2, side: .right, showAppleMenu: true))
        command(true)
        pass(5)
        XCTAssertEqual(reader.reads, 0, "the left key does not count")
        command(false)
        tap.show(KeyEvent(code: 54, kind: .flagsChanged, flags: KeyFlags.flags(forModifierCode: 54)!, time: clock.value))
        pass(0.9)
        XCTAssertEqual(reader.reads, 0)
        pass(0.2)
        XCTAssertEqual(reader.reads, 1)
        XCTAssertEqual(reader.appleMenu, true)
    }

    func testAnExceptionDoesNothingByHoldButTheActionStillShows() {
        start(settings: MenuShortcutsSettings(exceptions: ["test.editor"]))
        command(true)
        pass(3)
        XCTAssertEqual(reader.reads, 0)
        XCTAssertEqual(panels, [])
        action()
        XCTAssertEqual(reader.reads, 1)
    }

    func testDexteritysOwnProcessIsNeverAsked() {
        start()
        front.pid = ProcessInfo.processInfo.processIdentifier
        command(true)
        pass(3)
        XCTAssertEqual(reader.reads, 0)
        XCTAssertEqual(notices, [])
        action()
        XCTAssertEqual(reader.reads, 0)
        XCTAssertEqual(notices.count, 1, "the action says so")
    }

    // MARK: - Every end

    /// Each way the list must go, once while it is on screen and once while it is still being read.
    private func openSnippets() {
        var opened: Int?
        h.engine.onSnippetMenu = { if case .open(let session, _) = $0 { opened = session } }
        XCTAssertEqual(h.engine.execute(.runActions(actions: [.showSnippets]), from: .ui), .ok)
        let end = Date().addingTimeInterval(5)
        while opened == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard let opened else { return XCTFail("the snippets panel did not open") }
        XCTAssertEqual(panels.last ?? .closed, .closed, "two panels at once")
        // Closed again, so that the second time opens it too.
        _ = h.engine.execute(.closeSnippetMenu(session: opened), from: .ui)
    }

    func testEveryEndClosesAndStopsTheReading() {
        let ends: [(String, (MenuShortcutsEngineTests) -> Void)] = [
            ("Command let go", { $0.command(false) }),
            ("a key", { $0.tap.show(.down(8, at: $0.clock.value, flags: .command)) }),
            ("a click", { $0.pointer.quiet = 0; $0.pass(0.5) }),
            ("front app", { $0.h.engine.frontApp.activated("test.other") }),
            ("Pause", { _ = $0.h.engine.execute(.setPaused(paused: true), from: .ui) }),
            ("sleep", { _ in NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil) }),
            ("Secure Input", { $0.secure.set(true); $0.pass(0.6) }),
            ("the tap disabled", { $0.tap.disable() }),
            ("module off", { $0.turn(on: false) }),
            ("keyboard module off", { _ = $0.h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui) }),
            ("a changed setting", { _ = $0.h.engine.execute(.saveMenuShortcutsSettings(settings: MenuShortcutsSettings(holdSeconds: 2)), from: .ui) }),
            ("trigger recording", { _ = $0.h.engine.execute(.startTriggerRecording, from: .ui) }),
            ("shape recording", { _ = $0.h.engine.execute(.startShapeRecording, from: .ui) }),
            ("the snippets panel", { $0.openSnippets() }),
            ("Quit", { $0.h.engine.stop() })
        ]
        for (name, end) in ends {
            for onScreen in [true, false] {
                h?.tearDown()
                reader.reset()
                pointer.quiet = 100
                secure.set(false)
                panels = []
                start()
                if onScreen {
                    hold()
                } else {
                    command(true)
                    pass(0.6)
                    XCTAssertEqual(reader.reads, 1, name)
                }
                end(self)
                turnMain()
                if onScreen {
                    assertClosed(name)
                } else {
                    XCTAssertFalse(module.controller.isOpen, name)
                }
                XCTAssertGreaterThanOrEqual(reader.cancels, 1, "the reading is stopped: \(name)")
                reader.answer(list)
                turnMain()
                pass(5)
                XCTAssertFalse(isShown, "nothing comes after: \(name)")
                XCTAssertFalse(module.controller.holdsList, name)
                // Twice.
                end(self)
                turnMain()
                XCTAssertFalse(isShown, "twice: \(name)")
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
                turnMain()
            }
        }
    }

    func testNothingOpensWhilePausedRecordingOrSecure() {
        let states: [(String, (MenuShortcutsEngineTests) -> Void)] = [
            ("paused", { _ = $0.h.engine.execute(.setPaused(paused: true), from: .ui) }),
            ("trigger recording", { _ = $0.h.engine.execute(.startTriggerRecording, from: .ui) }),
            ("secure input", { $0.secure.set(true) })
        ]
        for (name, state) in states {
            h?.tearDown()
            reader.reset()
            secure.set(false)
            start()
            state(self)
            command(true)
            pass(3)
            XCTAssertEqual(reader.reads, 0, name)
            XCTAssertEqual(panels, [], name)
        }
    }

    // MARK: - The action

    private func action() {
        let rule = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.cmd, .opt])),
                        actions: [.showMenuShortcuts])
        XCTAssertEqual(h.engine.execute(.runActions(actions: rule.actions), from: .ui), .ok)
        // The actions queue, then main.
        let done = expectation(description: "action")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testTheActionShowsAListThatStaysUntilEscapeAClickOrTheTriggerAgain() {
        start()
        let ends: [(String, () -> Void)] = [
            ("Escape", { self.tap.show(.down(53, at: self.clock.value)); self.turnMain() }),
            ("a click", { self.pointer.quiet = 0; self.pass(0.2) }),
            ("the trigger again", { self.action() })
        ]
        for (name, end) in ends {
            pass(1)
            pointer.quiet = 100
            panels = []
            action()
            reader.answer(list)
            turnMain()
            pass(5)
            command(true)
            command(false)
            XCTAssertEqual(opened.count, 1, name)
            XCTAssertTrue(isShown, "it stays: \(name)")
            end()
            assertClosed(name)
        }
    }

    func testTheActionSaysWhenThereIsNothingToShow() {
        start()
        action()
        reader.answer(MenuShortcutList(complete: false))
        turnMain()
        XCTAssertEqual(notices.count, 1)
        XCTAssertEqual(opened, [])
        XCTAssertFalse(module.controller.isOpen)
    }

    func testTheActionWithTheModuleOffSaysSo() {
        start(on: false)
        action()
        XCTAssertEqual(reader.reads, 0)
        XCTAssertEqual(notices.count, 1)
    }

    // MARK: - It only looks

    /// The real tap: with somebody looking, every event goes on exactly as it came.
    private final class Looker: KeyObserving {
        var seen: [KeyEvent] = []
        var failures = 0
        func saw(_ event: KeyEvent) { seen.append(event) }
        func tapFailed() { failures += 1 }
    }

    /// While the keyboard is locked for cleaning or a macro is recorded, nothing else looks at any key.
    func testTheTapShowsNothingWhileLockedForCleaningOrRecording() {
        final class Lock: KeyCleaning {
            var isLocked = true
            var watches: Bool { isLocked }
            func judge(_ event: KeyEvent) -> CleaningVerdict { isLocked ? .swallow : .pass() }
            func tapFailed() {}
        }
        final class Recording: MacroKeySink {
            var records = true
            func heard(_ type: CGEventType, _ event: CGEvent) -> Bool { records }
        }
        let tap = KeyEventTap(installs: false), looker = Looker(), lock = Lock(), recording = Recording()
        tap.observer = looker
        func press() {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true)!
            event.type = .flagsChanged
            event.flags = .maskCommand
            _ = tap.handle(type: .flagsChanged, event: event)
        }
        tap.cleaning = lock
        press()
        XCTAssertEqual(looker.seen.count, 0, "locked for cleaning")
        lock.isLocked = false
        press()
        XCTAssertEqual(looker.seen.count, 1)
        tap.recording = recording
        press()
        XCTAssertEqual(looker.seen.count, 1, "a macro is recorded")
        recording.records = false
        press()
        XCTAssertEqual(looker.seen.count, 2)
    }

    func testTheTapShowsEveryEventAndChangesNone() {
        let tap = KeyEventTap(installs: false)
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: false))
        let looker = Looker()
        tap.observer = looker
        XCTAssertEqual(tap.mask, KeyEventTap.eventMask(armed: true))
        for type: CGEventType in [.flagsChanged, .keyDown, .keyUp] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: type == .flagsChanged ? 55 : 8, keyDown: type != .keyUp)!
            event.type = type
            event.flags = .maskCommand
            let out = tap.handle(type: type, event: event)
            XCTAssertTrue(out?.takeUnretainedValue() === event, "\(type.rawValue)")
            XCTAssertEqual(event.flags, .maskCommand)
        }
        XCTAssertEqual(looker.seen.count, 3)
        // Dexterity's own keys are not the user's.
        let own = CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: true)!
        own.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        _ = tap.handle(type: .keyDown, event: own)
        XCTAssertEqual(looker.seen.count, 3)
        _ = tap.handle(type: .tapDisabledByTimeout, event: own)
        XCTAssertEqual(looker.failures, 1)
    }

    // MARK: - Privacy

    /// No title, app name or key in the status, and none held after closing.
    func testNothingIsKeptOrSaid() {
        start()
        hold()
        command(false)
        var seen = Set<ObjectIdentifier>()
        func walk(_ value: Any, depth: Int) {
            guard depth < 6 else { return }
            if let text = value as? String {
                XCTAssertFalse(text.contains("Secret Item") || text.contains("Secret Menu") || text.contains("Secret Editor") || text.contains("⌘K"), text)
                return
            }
            if type(of: value) is AnyClass {
                guard seen.insert(ObjectIdentifier(value as AnyObject)).inserted else { return }
            }
            for child in Mirror(reflecting: value).children { walk(child.value, depth: depth + 1) }
        }
        walk(module.controller, depth: 0)
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else { return XCTFail("status") }
        XCTAssertFalse(String(describing: status).contains("Secret"))
    }

    /// The files of the feature log and write nothing.
    func testTheFilesNeitherLogNorWrite() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources")
        let app = sources.appendingPathComponent("../../App/Sources")
        var files = [sources.appendingPathComponent("DexterityEngine/Input/MenuShortcuts.swift"),
                     sources.appendingPathComponent("DexterityEngine/Modules/MenuShortcutsModule.swift"),
                     app.appendingPathComponent("MenuShortcutsPanel.swift")]
        let core = sources.appendingPathComponent("DexterityCore/MenuShortcuts")
        files += try FileManager.default.contentsOfDirectory(at: core, includingPropertiesForKeys: nil)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["dexLog", "print(", "NSLog", "os_log", "Logger(", ".write(to", "UserDefaults", "lastEvent"] {
                XCTAssertFalse(text.contains(word), "\(file.lastPathComponent) has \(word)")
            }
        }
    }
}

private final class FakeMenuReader: MenuReading {
    private let lock = NSLock()
    private var waiting: ((MenuShortcutList) -> Void)?
    private(set) var reads = 0
    private(set) var cancels = 0
    private(set) var pid: pid_t = 0
    private(set) var appleMenu = false

    /// The newest reading's answer, kept also after a cancel: a late answer.
    var done: ((MenuShortcutList) -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return waiting
    }

    func read(pid: pid_t, appleMenu: Bool, done: @escaping (MenuShortcutList) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        self.pid = pid
        self.appleMenu = appleMenu
        waiting = done
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancels += 1
    }

    func answer(_ list: MenuShortcutList) { done?(list) }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        waiting = nil
        reads = 0
        cancels = 0
    }
}

private final class FakeMenuTimer: MenuShortcutsTimer {
    private let lock = NSLock()
    private var delay: TimeInterval?
    private var block: (() -> Void)?
    private var setAt: TimeInterval = 0
    var due: TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return delay.map { setAt + $0 }
    }

    func set(_ delay: TimeInterval?, _ fire: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.delay = delay
        block = fire
        setAt = clock?() ?? 0
    }

    var clock: (() -> TimeInterval)?

    func fire() {
        lock.lock()
        let block = self.block
        delay = nil
        lock.unlock()
        block?()
    }
}
