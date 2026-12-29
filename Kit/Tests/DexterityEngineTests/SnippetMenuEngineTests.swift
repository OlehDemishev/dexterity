import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// The "Show snippets" panel through the engine, the keyboard module and the key tap (#109, ADR-0054 point 9). Fakes only.
final class SnippetMenuEngineTests: XCTestCase {
    private var t: TypingHarness!
    private var states: [SnippetMenuState] = []
    private var huds: [String] = []

    private let address = Snippet(name: "Address", abbreviation: ";addr", text: "12 Main Street")

    override func setUp() {
        super.setUp()
        t = TypingHarness()
        states = []
        huds = []
        t.h.engine.onSnippetMenu = { [unowned self] state in states.append(state) }
        t.h.engine.onShowHUD = { [unowned self] text in huds.append(text) }
    }

    override func tearDown() {
        t.tearDown()
        t = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func runShowSnippets() {
        XCTAssertEqual(t.h.engine.execute(.runActions(actions: [.showSnippets]), from: .ui), .ok)
    }

    /// Runs the action and returns what the panel was told to show.
    @discardableResult
    private func open(file: StaticString = #filePath, line: UInt = #line) -> (session: Int, ids: [String]) {
        let count = states.count
        runShowSnippets()
        let end = Date().addingTimeInterval(2)
        while states.count == count, Date() < end { t.pump(0.005) }
        guard case .open(let session, let entries)? = states.last, states.count > count else {
            XCTFail("the panel did not open", file: file, line: line)
            return (0, [])
        }
        return (session, entries.map(\.id))
    }

    private var isOpen: Bool {
        if case .open? = states.last { return true }
        return false
    }

    private func choose(_ id: String, _ session: Int) -> CommandResult {
        t.h.engine.execute(.insertSnippetFromMenu(id: id, session: session), from: .ui)
    }

    /// Lets the delayed insertion happen, up to its end.
    private func finish(file: StaticString = #filePath, line: UInt = #line) {
        t.pump(0.15)
        t.settle(file: file, line: line)
        t.pump(0.05)
    }

    private func assertNothingHeld(_ file: StaticString = #filePath, _ line: UInt = #line) {
        XCTAssertEqual(t.world.down, [], "a key stayed down in the app", file: file, line: line)
        XCTAssertFalse(t.isInserting, file: file, line: line)
    }

    private func assertNothingInserted(_ file: StaticString = #filePath, _ line: UInt = #line) {
        XCTAssertEqual(t.world.text, "", file: file, line: line)
        XCTAssertEqual(t.clipboard.puts, [], file: file, line: line)
        assertNothingHeld(file, line)
    }

    // MARK: - The list

    func testThePanelListsOnlyWhatMayBeInsertedIntoTheAppInFront() throws {
        t.save(address)
        t.save(Snippet(name: "off", text: "x", enabled: false))
        t.save(Snippet(name: "elsewhere", text: "x", onlyInApps: ["other.app"]))
        t.save(Snippet(name: "not here", text: "x", exceptApps: [TypingHarness.front]))
        t.save(Snippet(name: "here", text: "menu only", onlyInApps: [TypingHarness.front]))
        let names = t.list().snippets.filter { ["Address", "here"].contains($0.name) }.map(\.id)
        XCTAssertEqual(open().ids, names)
    }

    func testAWaitingSnippetIsNotListedAndCannotBeChosen() throws {
        t.save(address)
        var outside = t.list().snippets[0]
        outside.text = "changed outside"
        try writeText(String(decoding: JSONEncoder().encode(SnippetFile(snippets: [outside])), as: UTF8.self), to: t.h.store.snippetsURL)
        t.execute(.reloadConfig)
        XCTAssertEqual(t.list().waiting.count, 1)
        let menu = open()
        XCTAssertEqual(menu.ids, [])
        XCTAssertNotEqual(choose(outside.id, menu.session), .ok)
        finish()
        assertNothingInserted()
    }

    // MARK: - Inserting

    func testTheChosenSnippetIsTypedWithNothingDeleted() {
        t.save(address)
        t.world.before = "to "
        let menu = open()
        XCTAssertEqual(choose(address.id, menu.session), .ok)
        XCTAssertEqual(states.last, .closed)
        finish()
        XCTAssertEqual(t.world.text, "to 12 Main Street")
        XCTAssertFalse(t.world.log.contains("\(TypingKeys.delete)d"))
        XCTAssertEqual(t.clipboard.textReads, 0)
        assertNothingHeld()
        XCTAssertEqual(huds, [])
    }

    func testWithoutAnAbbreviationTheControllerIsThereOnlyForTheInsertion() {
        let menuOnly = Snippet(name: "n", text: "hello")
        t.save(menuOnly)
        XCTAssertNil(t.tap.typing)
        let menu = open()
        XCTAssertNil(t.tap.typing, "no character is read while the panel is open")
        XCTAssertEqual(choose(menuOnly.id, menu.session), .ok)
        finish()
        XCTAssertEqual(t.world.text, "hello")
        XCTAssertNil(t.tap.typing, "and none afterwards")
        XCTAssertNil(t.onInput { [module = t.module] in module.typingController })
        // A second time works the same.
        let again = open()
        XCTAssertEqual(choose(menuOnly.id, again.session), .ok)
        finish()
        XCTAssertEqual(t.world.text, "hellohello")
        XCTAssertNil(t.tap.typing)
    }

    func testAPastedSnippetGoesThroughTheClipboardAndGivesItBack() {
        let lines = Snippet(name: "lines", text: "one\ntwo")
        t.save(lines)
        let menu = open()
        XCTAssertEqual(choose(lines.id, menu.session), .ok)
        finish()
        XCTAssertEqual(t.clipboard.puts, ["one\ntwo"])
        XCTAssertEqual(t.world.text, "one\ntwo")
        t.pump(1.0)
        XCTAssertEqual(t.clipboard.restores, 1)
        assertNothingHeld()
    }

    func testAChoiceOfAnotherOpeningOrOfASnippetNotListedDoesNothing() {
        t.save(address)
        let off = Snippet(name: "off", text: "secret", enabled: false)
        t.save(off)
        let first = open()
        XCTAssertNotEqual(choose(address.id, first.session + 1), .ok)
        XCTAssertNotEqual(choose(off.id, first.session), .ok)
        XCTAssertNotEqual(choose("nothing", first.session), .ok)
        XCTAssertEqual(t.h.engine.execute(.closeSnippetMenu(session: first.session + 1), from: .ui), .ok)
        XCTAssertTrue(isOpen)
        XCTAssertEqual(t.h.engine.execute(.closeSnippetMenu(session: first.session), from: .ui), .ok)
        XCTAssertEqual(states.last, .closed)
        XCTAssertNotEqual(choose(address.id, first.session), .ok, "closed")
        finish()
        assertNothingInserted()
    }

    func testOnlyTheAppsOwnPanelMayChoose() {
        t.save(address)
        let menu = open()
        for transport in [Transport.cli, .mcp, .http, .url] {
            let result = t.h.engine.execute(.insertSnippetFromMenu(id: address.id, session: menu.session), from: transport)
            XCTAssertNotEqual(result, .ok)
        }
        finish()
        assertNothingInserted()
    }

    // MARK: - Every end

    /// Each way the panel ends, before anything was chosen: it is closed and a late choice does nothing.
    private func assertEnds(_ file: StaticString = #filePath, _ line: UInt = #line, _ end: () -> Void) {
        let menu = open(file: file, line: line)
        end()
        t.pump(0.05)
        XCTAssertEqual(states.last, .closed, file: file, line: line)
        XCTAssertNotEqual(choose(address.id, menu.session), .ok, file: file, line: line)
        finish(file: file, line: line)
        assertNothingInserted(file, line)
    }

    /// The same end between the choice and the moment the text goes: nothing is inserted.
    private func assertCancels(_ file: StaticString = #filePath, _ line: UInt = #line, _ end: () -> Void) {
        let menu = open(file: file, line: line)
        XCTAssertEqual(choose(address.id, menu.session), .ok, file: file, line: line)
        end()
        finish(file: file, line: line)
        assertNothingInserted(file, line)
    }

    func testAnotherAppEndsIt() {
        t.save(address)
        assertEnds { t.front("other.app") }
        t.front()
        assertCancels { t.front("other.app") }
    }

    func testGoingAwayAndBackStillEndsIt() {
        t.save(address)
        assertCancels {
            t.front("other.app")
            t.front()
        }
    }

    func testPauseEndsIt() {
        t.save(address)
        assertEnds { t.execute(.setPaused(paused: true)) }
        runShowSnippets()
        t.pump(0.1)
        XCTAssertEqual(states.last, .closed, "paused, it does not open")
        t.execute(.setPaused(paused: false))
        assertCancels { t.execute(.setPaused(paused: true)) }
        t.execute(.setPaused(paused: false))
        // Paused and resumed before the text goes: it was still ended.
        assertCancels {
            t.execute(.setPaused(paused: true))
            t.execute(.setPaused(paused: false))
        }
    }

    func testRecordingATriggerEndsIt() {
        t.save(address)
        assertEnds { _ = t.h.engine.execute(.startTriggerRecording, from: .ui) }
        _ = t.h.engine.execute(.cancelTriggerRecording, from: .ui)
    }

    func testSleepEndsIt() {
        t.save(address)
        let center = NSWorkspace.shared.notificationCenter
        for (start, end) in [(NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
                             (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
                             (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)] {
            assertEnds { center.post(name: start, object: nil) }
            center.post(name: end, object: nil)
            assertCancels { center.post(name: start, object: nil) }
            center.post(name: end, object: nil)
        }
    }

    func testStoppingTheModuleEndsIt() {
        t.save(address)
        assertEnds { t.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false)) }
        t.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true))
        assertCancels { t.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false)) }
    }

    func testAReloadOrASaveEndsIt() {
        t.save(address)
        assertEnds { t.execute(.reloadConfig) }
        assertCancels { t.execute(.reloadConfig) }
        assertCancels { t.save(Snippet(name: "other", text: "y")) }
    }

    func testQuitEndsIt() {
        t.save(address)
        assertCancels { t.h.engine.stop() }
        XCTAssertEqual(states.last, .closed)
    }

    func testASecondShowSnippetsClosesIt() {
        t.save(address)
        let menu = open()
        runShowSnippets()
        t.pump(0.1)
        XCTAssertEqual(states.count, 2, "closed, not opened again")
        XCTAssertEqual(states.last, .closed)
        XCTAssertNotEqual(choose(address.id, menu.session), .ok)
        finish()
        assertNothingInserted()
        XCTAssertNotEqual(open().session, menu.session)
    }

    // MARK: - Where nothing goes

    private func assertDoesNotOpen(_ file: StaticString = #filePath, _ line: UInt = #line) {
        let count = states.count
        runShowSnippets()
        t.pump(0.1)
        XCTAssertEqual(states.count, count, file: file, line: line)
    }

    func testItDoesNotOpenOverSecureInputDexterityOrAnExcludedApp() throws {
        t.save(address)
        t.system.secure.set(true)
        assertDoesNotOpen()
        XCTAssertEqual(huds.count, 1)
        t.system.secure.set(false)
        t.front(try XCTUnwrap(Bundle.main.bundleIdentifier))
        assertDoesNotOpen()
        try writeText(#"{"excludedApps":["game"]}"#, to: t.h.store.configURL)
        t.execute(.reloadConfig)
        t.front("game")
        assertDoesNotOpen()
        t.front()
        open()
    }

    func testNothingIsInsertedIfSecureInputCameOnAfterTheChoice() {
        t.save(address)
        assertCancels { t.system.secure.set(true) }
        XCTAssertEqual(huds.count, 1)
    }

    /// Between the wait for the clipboard and the wake event the gate is asked once more, inside the key tap.
    func testNothingGoesIfSecureInputOrAClickCameBetweenPreparingAndTheText() {
        let lines = Snippet(name: "lines", text: "one\ntwo")
        t.save(lines)
        for spoil in [{ [system = t.system] in system.secure.set(true) },
                      { [system = t.system] in system.sinceClick.set(0) },
                      { [t = t!] in t.front("other.app") }] {
            let menu = open()
            let wakes = t.system.wakes
            XCTAssertEqual(choose(lines.id, menu.session), .ok)
            let end = Date().addingTimeInterval(2)
            while t.system.wakes == wakes, Date() < end { t.pump(0.002) }
            XCTAssertGreaterThan(t.system.wakes, wakes, "the text was never prepared")
            spoil()
            t.settle()
            XCTAssertEqual(t.world.text, "")
            assertNothingHeld()
            t.system.secure.set(false)
            t.system.sinceClick.set(.infinity)
            t.front()
            t.pump(1.0)
        }
        XCTAssertFalse(huds.isEmpty, "the user is told")
        XCTAssertEqual(t.clipboard.restores, t.clipboard.puts.count, "the clipboard came back each time")
    }

    // MARK: - While it is open

    func testTypingInThePanelFiresNoAbbreviationAndNoTypedRule() {
        t.save(address)
        t.execute(.upsertRule(rule: Rule(name: "typed", trigger: .typedText(text: ";hi", wordStart: true, exactCase: false),
                                         actions: [.showHUD(text: "fired")])))
        let menu = open()
        t.type(";addr ;hi ")
        t.pump(0.1)
        XCTAssertEqual(t.world.text, ";addr ;hi ", "the keys pass as typed (to the panel)")
        XCTAssertFalse(huds.contains("fired"))
        XCTAssertFalse(t.isInserting)
        XCTAssertEqual(t.h.engine.status.lastEvent, EngineStatus().lastEvent)
        // And after it closed, nothing typed in it counts.
        XCTAssertEqual(t.h.engine.execute(.closeSnippetMenu(session: menu.session), from: .ui), .ok)
        t.type(";addr ")
        XCTAssertEqual(t.world.text, ";addr ;hi 12 Main Street ")
    }

    func testWhatWasTypedBeforeThePanelCountsNoMore() {
        t.save(address)
        t.type(";ad")
        let menu = open()
        XCTAssertEqual(t.h.engine.execute(.closeSnippetMenu(session: menu.session), from: .ui), .ok)
        t.type("dr ")
        XCTAssertEqual(t.world.text, ";addr ")
    }

    /// A reload that changes no abbreviation leaves the insertion under way: only the gate asked as the text goes stops it.
    func testAReloadBetweenPreparingAndTheTextStopsIt() {
        let lines = Snippet(name: "lines", abbreviation: ";ll", text: "one\ntwo")
        t.save(lines)
        let menu = open()
        XCTAssertEqual(choose(lines.id, menu.session), .ok)
        let end = Date().addingTimeInterval(2)
        while t.system.wakes == 0, Date() < end { t.pump(0.002) }
        t.execute(.reloadConfig)
        t.settle()
        XCTAssertEqual(t.world.text, "")
        assertNothingHeld()
    }

    func testAShortcutRuleDoesNotRunWhileOpenButTheOneThatShowsThePanelClosesIt() {
        t.save(address)
        let combo = KeyCombo(key: "j", modifiers: [.cmd])
        let other = KeyCombo(key: "k", modifiers: [.cmd])
        t.execute(.upsertRule(rule: Rule(name: "panel", trigger: .keyboardShortcut(combo: combo), actions: [.showSnippets])))
        t.execute(.upsertRule(rule: Rule(name: "other", trigger: .keyboardShortcut(combo: other), actions: [.showHUD(text: "fired")])))
        let code = UInt16(KeyCodes.code(for: "j")!), otherCode = UInt16(KeyCodes.code(for: "k")!)
        t.press(code, "j", flags: .maskCommand)
        t.pump(0.15)
        XCTAssertTrue(isOpen)
        t.press(otherCode, "k", flags: .maskCommand)
        t.pump(0.15)
        XCTAssertFalse(huds.contains("fired"))
        XCTAssertTrue(isOpen)
        t.press(code, "j", flags: .maskCommand)
        t.pump(0.15)
        XCTAssertEqual(states.last, .closed)
        t.press(otherCode, "k", flags: .maskCommand)
        t.pump(0.15)
        XCTAssertEqual(huds, ["fired"])
    }
}
