import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// From the choice in the "Show snippets" panel to the text (#109): the insertion begins at the choice, so keys and clicks
/// after it cannot land before the text or move it, and a choice made with the mouse keeps the panel for a double click.
/// Fakes only.
final class SnippetMenuChoiceTests: XCTestCase {
    private var t: TypingHarness!
    private var states: [SnippetMenuState] = []
    private var huds: [String] = []
    private let hello = Snippet(name: "Hello", text: "hello")

    override func setUp() {
        super.setUp()
        start(TypingHarness())
    }

    private func start(_ harness: TypingHarness) {
        t = harness
        states = []
        huds = []
        t.h.engine.onSnippetMenu = { [unowned self] state in states.append(state) }
        t.h.engine.onShowHUD = { [unowned self] text in huds.append(text) }
        t.save(hello)
    }

    override func tearDown() {
        t.tearDown()
        t = nil
        super.tearDown()
    }

    private var isOpen: Bool {
        if case .open? = states.last { return true }
        return false
    }

    private func show() {
        XCTAssertEqual(t.h.engine.execute(.runActions(actions: [.showSnippets]), from: .ui), .ok)
    }

    private func open(file: StaticString = #filePath, line: UInt = #line) -> Int {
        let count = states.count
        show()
        let end = Date().addingTimeInterval(2)
        while states.count == count, Date() < end { t.pump(0.002) }
        guard case .open(let session, _)? = states.last, states.count > count else {
            XCTFail("the panel did not open", file: file, line: line)
            return -1
        }
        return session
    }

    @discardableResult
    private func choose(_ id: String, _ session: Int, mouse: TimeInterval = 0) -> CommandResult {
        t.h.engine.execute(.insertSnippetFromMenu(id: id, session: session, afterClicks: mouse), from: .ui)
    }

    private func finish(file: StaticString = #filePath, line: UInt = #line) {
        t.pump(0.08)
        t.settle(file: file, line: line)
        t.pump(0.02)
        XCTAssertEqual(t.world.down, [], "a key stayed down", file: file, line: line)
    }

    // MARK: - From the choice on

    func testAClickAfterTheChoiceAndBeforeTheTextStopsIt() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session), .ok)
        let click = Date()
        let end = Date().addingTimeInterval(2)
        while t.system.wakes == 0, Date() < end {
            t.system.sinceClick.set(Date().timeIntervalSince(click))
            t.pump(0.001)
        }
        t.system.sinceClick.set(Date().timeIntervalSince(click))
        t.settle()
        t.pump(0.05)
        XCTAssertEqual(t.world.text, "", "the text went where the click put the cursor")
        XCTAssertEqual(huds.count, 1)
    }

    func testKeysTypedAfterTheChoiceComeAfterTheText() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session), .ok)
        t.keys("xy")
        XCTAssertEqual(t.world.text, "", "a key went before the text")
        finish()
        XCTAssertEqual(t.world.text, "helloxy")
    }

    // MARK: - With the mouse

    func testAChoiceWithTheMouseKeepsThePanelAndHoldsTheKeys() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session, mouse: 0.4), .ok)
        XCTAssertTrue(isOpen, "the panel closed before a double click could end on it")
        XCTAssertTrue(t.isInserting, "the keys are not held yet")
        t.keys("x")
        // The second click of the double click: on the panel, before it closes.
        t.system.sinceClick.set(0.2)
        t.pump(0.2)
        XCTAssertTrue(isOpen)
        XCTAssertEqual(t.world.text, "")
        t.pump(0.3)
        XCTAssertEqual(states.last, .closed)
        finish()
        XCTAssertEqual(t.world.text, "hellox", "the second click of a double click stopped it")
        XCTAssertEqual(huds, [])
    }

    func testAPanelThatStaysLongerThanTheWatchdogStillInserts() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session, mouse: TypingController.watchdog + 0.2), .ok)
        t.pump(TypingController.watchdog + 0.3)
        finish()
        XCTAssertEqual(t.world.text, "hello")
    }

    /// Every end while the panel still shows the choice: nothing is inserted and the keys come back at once.
    private func assertTakenBack(_ file: StaticString = #filePath, _ line: UInt = #line, _ end: (Int) -> Void) {
        huds = []
        let session = open(file: file, line: line)
        XCTAssertEqual(choose(hello.id, session, mouse: 0.3), .ok, file: file, line: line)
        t.keys("x")
        let posted = t.system.posted.count
        end(session)
        t.pump(0.05)
        XCTAssertFalse(t.isInserting, "the keys are still held", file: file, line: line)
        XCTAssertGreaterThan(t.system.posted.count, posted, "the held key was not given back", file: file, line: line)
        XCTAssertEqual(states.last, .closed, file: file, line: line)
        t.pump(0.4)
        XCTAssertEqual(t.world.text, "", file: file, line: line)
        XCTAssertEqual(huds.count, 1, "said once: \(huds)", file: file, line: line)
    }

    func testDismissingAnotherAppPauseAndAReloadTakeAMouseChoiceBack() {
        assertTakenBack { session in t.execute(.closeSnippetMenu(session: session)) }
        assertTakenBack { _ in t.front("other.app") }
        t.front()
        assertTakenBack { _ in t.execute(.setPaused(paused: true)) }
        t.execute(.setPaused(paused: false))
        assertTakenBack { _ in t.execute(.reloadConfig) }
        assertTakenBack { _ in show() }
    }

    // MARK: - Refusals

    func testAnInsertionUnderWayRefusesAnother() {
        let module = t.module
        XCTAssertTrue(module.insertSnippet(hello, front: TypingHarness.front, panelStays: 0, allowed: { true }))
        XCTAssertFalse(module.insertSnippet(hello, front: TypingHarness.front, panelStays: 0, allowed: { true }))
        let session = open()
        XCTAssertEqual(choose(hello.id, session), .ok, "opening the panel ended the earlier one")
        XCTAssertNotEqual(choose(hello.id, session), .ok, "a second choice")
        finish()
        XCTAssertEqual(t.world.text, "hello")
    }

    func testAControllerIsNotTakenAwayWhileItInserts() {
        XCTAssertTrue(t.module.insertSnippet(hello, front: TypingHarness.front, panelStays: 0, allowed: { true }))
        t.onInput { [module = t.module] in module.retire(module.typingController) }
        XCTAssertTrue(t.isInserting)
        XCTAssertNotNil(t.tap.typing)
        t.module.releaseSnippet()
        finish()
        XCTAssertEqual(t.world.text, "hello")
        XCTAssertNil(t.tap.typing)
    }

    func testWithTheKeyTapOffItNeitherOpensNorInserts() {
        let session = open()
        t.onInput { [tap = t.tap] in tap.stop() }
        XCTAssertNotEqual(choose(hello.id, session), .ok)
        XCTAssertEqual(huds.count, 1)
        show()
        t.pump(0.1)
        XCTAssertEqual(states.last, .closed)
        XCTAssertEqual(huds.count, 2)
        XCTAssertFalse(t.isInserting)
    }

    func testWhileTheAppSwitcherHoldsCommandItNeitherOpensNorInserts() {
        t.tearDown()
        let keys = FakeSwitcherKeys()
        start(TypingHarness(switcherKeys: keys))
        let session = open()
        let switcher = t.h.engine.appKeys
        XCTAssertTrue(switcher.begin(token: 1))
        let end = Date().addingTimeInterval(2)
        while !switcher.isHolding, Date() < end { t.pump(0.002) }
        XCTAssertTrue(switcher.isHolding)
        XCTAssertNotEqual(choose(hello.id, session), .ok)
        XCTAssertFalse(t.isInserting)
        let count = states.count
        show()
        t.pump(0.05)
        XCTAssertEqual(states.count, count, "opened while Command is held")
        switcher.finish(token: 1, pick: false)
        while switcher.isHolding, Date() < end { t.pump(0.002) }
    }

    func testOverDexterityAndAnExcludedAppTheReasonIsSaid() throws {
        try writeText(#"{"excludedApps":["game"]}"#, to: t.h.store.configURL)
        t.execute(.reloadConfig)
        for app in ["game", try XCTUnwrap(Bundle.main.bundleIdentifier)] {
            huds = []
            t.front(app)
            show()
            t.pump(0.05)
            XCTAssertEqual(huds, [SnippetRefusal.notHere.message])
        }
        XCTAssertEqual(states, [])
    }

    // MARK: - A composing input method

    func testWithAnInputMethodThatComposesTheTextIsPastedAndNothingIsWatched() {
        t.inputMethods.composing = true
        let session = open()
        XCTAssertEqual(choose(hello.id, session), .ok)
        finish()
        XCTAssertEqual(t.clipboard.puts, ["hello"])
        XCTAssertEqual(t.world.text, "hello")
        XCTAssertEqual(t.inputMethods.starts, 0, "the input source is watched without an abbreviation")
    }
}
