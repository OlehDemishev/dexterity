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
        // The second click of the double click: on the panel, before it closes.
        t.pump(0.1)
        t.system.click()
        XCTAssertTrue(isOpen)
        XCTAssertEqual(t.world.text, "")
        t.pump(0.4)
        XCTAssertEqual(states.last, .closed)
        finish()
        XCTAssertEqual(t.world.text, "hello", "the second click of a double click stopped it")
        XCTAssertEqual(huds, [])
    }

    func testAKeyTypedWhileThePanelStaysClosesItAtOnceAndTheTextGoes() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session, mouse: 2), .ok)
        t.keys("x")
        t.pump(0.05)
        XCTAssertEqual(states.last, .closed, "a key: no second click is coming")
        finish()
        XCTAssertEqual(t.world.text, "hellox")
        XCTAssertEqual(huds, [])
    }

    // MARK: - How long keys wait

    /// Seconds from `start` until the insertion is over, its wake never coming. `hang` is how long main does nothing
    /// first: the keys must come back from the input thread alone.
    private func over(since start: Date, hang: TimeInterval = 0, file: StaticString = #filePath, line: UInt = #line) -> TimeInterval {
        let posted = t.system.posted.count
        var back: TimeInterval?
        while Date().timeIntervalSince(start) < hang {
            if back == nil, !t.isInserting { back = Date().timeIntervalSince(start) }
            Thread.sleep(forTimeInterval: 0.01)
        }
        while t.isInserting, Date().timeIntervalSince(start) < 5 { t.pump(0.005) }
        let took = back ?? Date().timeIntervalSince(start)
        XCTAssertFalse(t.isInserting, file: file, line: line)
        XCTAssertGreaterThanOrEqual(t.system.posted.count, posted, file: file, line: line)
        // Lets the panel's timer and the release run out before the next one.
        t.pump(2.1 - min(2, Date().timeIntervalSince(start)))
        return took
    }

    private func heldFromTheFirstKey(mouse: TimeInterval, hang: TimeInterval = 0, shiftOnly: Bool = false,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let session = open(file: file, line: line)
        XCTAssertEqual(choose(hello.id, session, mouse: mouse), .ok, file: file, line: line)
        let start = Date()
        if shiftOnly {
            let shift = TypingKeys.event(56, down: true, flags: .maskShift)
            shift.type = .flagsChanged
            t.deliver(shift)
        } else {
            t.keys("x")
        }
        let took = over(since: start, hang: hang, file: file, line: line)
        XCTAssertGreaterThan(took, 0.85, "given up early", file: file, line: line)
        XCTAssertLessThan(took, 1.3, "keys waited longer than a second", file: file, line: line)
    }

    func testAKeyWaitsOneSecondWhenChosenWithTheKeyboard() { heldFromTheFirstKey(mouse: 0) }
    func testAKeyWaitsOneSecondWithTheMouse() { heldFromTheFirstKey(mouse: 0.5) }
    func testAKeyWaitsOneSecondWithThePanelStayingTwo() { heldFromTheFirstKey(mouse: 2) }
    func testAKeyWaitsOneSecondWithAMainThreadThatIsLate() { heldFromTheFirstKey(mouse: 0.5, hang: 0.8) }
    func testAKeyWaitsOneSecondWithAMainThreadThatHangs() { heldFromTheFirstKey(mouse: 0.5, hang: 1.6) }
    /// A modifier does not close the panel, and the panel closing later does not start the second again.
    func testThePanelClosingDoesNotStartTheSecondAgain() { heldFromTheFirstKey(mouse: 0.6, shiftOnly: true) }

    func testWithNoKeyHeldItEndsASecondAfterThePanelShouldBeGone() {
        for hang in [0, 1.8] {
            let session = open()
            XCTAssertEqual(choose(hello.id, session, mouse: 0.5), .ok)
            let took = over(since: Date(), hang: hang)
            XCTAssertGreaterThan(took, 1.35, "hang \(hang)")
            XCTAssertLessThan(took, 1.8, "hang \(hang)")
        }
    }

    // MARK: - Escape after the choice

    private func assertEscapeTakesItBack(mouse: TimeInterval, keyFirst: Bool, file: StaticString = #filePath, line: UInt = #line) {
        huds = []
        let session = open(file: file, line: line)
        XCTAssertEqual(choose(hello.id, session, mouse: mouse), .ok, file: file, line: line)
        if keyFirst { t.keys("x") }
        let posted = t.system.posted.count, seen = t.world.log.count
        XCTAssertFalse(t.deliver(TypingKeys.event(53, down: true)), "Escape reached the app", file: file, line: line)
        XCTAssertFalse(t.isInserting, "the other keys are still held", file: file, line: line)
        // The controller may be retired by now: the up of Escape is still not the app's.
        t.pump(0.02)
        XCTAssertFalse(t.deliver(TypingKeys.event(53, down: false)), "the up of Escape reached the app", file: file, line: line)
        let given = t.system.posted.dropFirst(posted).map { $0.getIntegerValueField(.keyboardEventKeycode) }
        XCTAssertEqual(given.count, keyFirst ? 2 : 0, "what else was held is given back: \(given)", file: file, line: line)
        XCTAssertFalse(given.contains(53), file: file, line: line)
        t.pump(0.5)
        XCTAssertEqual(t.world.log.count, seen, "something was typed", file: file, line: line)
        XCTAssertEqual(states.last, .closed, file: file, line: line)
        XCTAssertEqual(huds, [SnippetRefusal.notInserted.message], file: file, line: line)
    }

    func testEscapeAfterAMouseChoiceTakesItBack() { assertEscapeTakesItBack(mouse: 0.3, keyFirst: false) }
    func testEscapeAfterAKeyboardChoiceTakesItBack() { assertEscapeTakesItBack(mouse: 0, keyFirst: false) }
    func testEscapeAfterAKeyTakesItBack() { assertEscapeTakesItBack(mouse: 0.3, keyFirst: true) }

    /// Rules saved, a reload or the last abbreviation deleted while Escape is still down: its repeats and its up stay ours.
    func testEscapeHeldWhileTheRulesAreBuiltAgainNeverReachesTheApp() {
        let short = Snippet(abbreviation: ";pp", text: "PP")
        let changes: [(String, () -> Void)] = [
            ("a reload", { self.t.execute(.reloadConfig) }),
            ("a saved rule", { self.t.execute(.upsertRule(rule: Rule(name: "r", trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.cmd])),
                                                                     actions: [.showHUD(text: "j")]))) }),
            ("the abbreviation deleted", { self.t.execute(.deleteSnippet(id: short.id)) })
        ]
        for (name, change) in changes {
            if name == "the abbreviation deleted" { t.save(short) }
            let session = open()
            XCTAssertEqual(choose(hello.id, session, mouse: 0.3), .ok, name)
            XCTAssertFalse(t.deliver(TypingKeys.event(53, down: true)), name)
            t.pump(0.02)
            change()
            t.front()
            XCTAssertFalse(t.deliver(TypingKeys.event(53, down: true, isRepeat: true)), "\(name): a repeat reached the app")
            XCTAssertFalse(t.deliver(TypingKeys.event(53, down: false)), "\(name): the up reached the app")
            t.pump(0.02)
            XCTAssertNil(t.onInput { [module = t.module] in module.typingController }, "\(name): the controller stayed")
            XCTAssertTrue(t.deliver(TypingKeys.event(53, down: true)), "\(name): the next Escape is the app's")
            t.deliver(TypingKeys.event(53, down: false))
        }
    }

    /// A slow double-click setting: what is let go after the click does not use up the second.
    func testAKeyLetGoAfterAMouseChoiceLetsTheTextGo() {
        for modifier in [true, false] {
            t.world.before = ""
            let session = open()
            XCTAssertEqual(choose(hello.id, session, mouse: 1.5), .ok)
            t.deliver(letGo(modifier: modifier))
            finish()
            XCTAssertEqual(t.world.text, hello.text, "modifier: \(modifier)")
            XCTAssertEqual(huds, [], "modifier: \(modifier)")
        }
    }

    /// ⌘ of the shortcut that opened the panel comes up between the two clicks: the panel is still there for the second one.
    func testAKeyLetGoBetweenTheClicksOfADoubleClickKeepsThePanel() {
        for modifier in [true, false] {
            t.world.before = ""
            let session = open()
            let start = Date()
            XCTAssertEqual(choose(hello.id, session, mouse: 0.3), .ok)
            t.pump(0.03)
            t.deliver(letGo(modifier: modifier))
            // By when it closed, not by a look at a fixed moment: a slow machine only makes it later.
            while states.last != .closed, Date().timeIntervalSince(start) < 2 { t.pump(0.005) }
            XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.29, "the second click would reach the app, modifier: \(modifier)")
            finish()
            XCTAssertEqual(t.world.text, hello.text, "modifier: \(modifier)")
            XCTAssertEqual(huds, [], "modifier: \(modifier)")
        }
    }

    private func letGo(modifier: Bool) -> CGEvent {
        let event = TypingKeys.event(modifier ? 55 : 38, down: false)
        if modifier { event.type = .flagsChanged }
        return event
    }

    /// The up of the completing key was never seen, then its abbreviation goes: the key's next press ends the wait for it.
    func testALostUpDoesNotKeepTheControllerOnceTheAbbreviationIsGone() {
        let short = Snippet(abbreviation: ";pp", text: "PP"), code = TypingKeys.code(for: "p")
        t.save(short)
        t.keys(";p")
        t.down(code, "p")
        t.settle()
        t.execute(.deleteSnippet(id: short.id))
        t.front()
        XCTAssertNotNil(t.onInput { [module = t.module] in module.typingController }, "it still waits for the up")
        t.press(code, "p")
        t.pump(0.02)
        XCTAssertNil(t.onInput { [module = t.module] in module.typingController })
        XCTAssertEqual(t.world.text, "PPp")
    }

    func testWithNoAbbreviationTheControllerGoesAfterTheUpOfEscape() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session), .ok)
        t.deliver(TypingKeys.event(53, down: true))
        t.pump(0.05)
        XCTAssertNotNil(t.tap.typing)
        XCTAssertFalse(t.deliver(TypingKeys.event(53, down: false)))
        t.pump(0.05)
        XCTAssertNil(t.tap.typing)
    }

    func testAPanelThatStaysLongerThanTheWatchdogStillInserts() {
        let session = open()
        XCTAssertEqual(choose(hello.id, session, mouse: TypingController.watchdog + 0.2), .ok)
        t.pump(TypingController.watchdog + 0.3)
        finish()
        XCTAssertEqual(t.world.text, "hello")
    }

    /// Every end while the panel still shows the choice: nothing is inserted and the keys come back at once.
    private func assertTakenBack(anotherOpens: Bool = false, _ file: StaticString = #filePath, _ line: UInt = #line,
                                 _ end: (Int) -> Void) {
        huds = []
        let session = open(file: file, line: line)
        XCTAssertEqual(choose(hello.id, session, mouse: 0.3), .ok, file: file, line: line)
        t.keys("x")
        let posted = t.system.posted.count
        end(session)
        t.pump(0.05)
        XCTAssertFalse(t.isInserting, "the keys are still held", file: file, line: line)
        XCTAssertGreaterThan(t.system.posted.count, posted, "the held key was not given back", file: file, line: line)
        XCTAssertEqual(isOpen, anotherOpens, file: file, line: line)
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
        // The key closed the panel of the choice at once, so this opens the next one; the choice is given up all the same.
        assertTakenBack(anotherOpens: true) { _ in show() }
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
