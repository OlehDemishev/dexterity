import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// The module "Keyboard layouts" (#110, ADR-0055 points 5 to 9) on the engine with fake layouts and a fake text cursor. Nothing of
/// this Mac is switched or asked.
final class LayoutModuleEngineTests: XCTestCase {
    private var h: EngineHarness!
    private let layouts = FakeKeyboardLayouts()
    private let caret = FakeCaretReader()
    private let secure = Atomic(false)
    private var module: LayoutsModule!
    private var labels: [LayoutLabelState] = []
    private var notices: [String] = []
    private let editor = "test.editor", chat = "test.chat", other = "test.other"
    private let one = "test.one", two = "test.two", three = "test.three"

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(on: Bool = true, settings: LayoutModuleSettings? = nil, trusted: Bool = true, root: URL? = nil) {
        let secure = self.secure
        module = LayoutsModule(caret: caret)
        h = EngineHarness(accessibilityTrusted: trusted, root: root, secureInput: { secure.value }, keyboardLayouts: layouts,
                          layoutsModule: module)
        h.engine.onShowHUD = { [weak self] in self?.notices.append($0) }
        h.engine.onLayoutLabel = { [weak self] in self?.labels.append($0) }
        h.engine.start()
        h.engine.frontApp.activated(other)
        if on { turn(on: true) }
        if let settings { save(settings) }
        labels = []
    }

    private func turn(on: Bool) {
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "layouts", enabled: on), from: .ui), .ok)
    }

    private func save(_ settings: LayoutModuleSettings) {
        XCTAssertEqual(h.engine.execute(.saveLayoutSettings(settings: settings), from: .ui), .ok)
    }

    private func front(_ app: String?) { h.engine.frontApp.activated(app) }

    private var listed: LayoutModuleSettings {
        LayoutModuleSettings(apps: [AppLayout(app: editor, layout: two), AppLayout(app: chat, layout: three)])
    }

    private var shown: [LayoutLabel] {
        labels.compactMap { if case .show(let label) = $0 { return label } else { return nil } }
    }

    /// Runs the main queue once, so that what was put on it is done.
    private func turnMain() {
        let done = expectation(description: "main")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    // MARK: - Off and on

    func testOffUntilSwitchedOnAndThenItObservesNothing() {
        start(on: false)
        save(listed)
        guard case .modules(let modules) = h.engine.execute(.listModules, from: .ui) else { return XCTFail("modules") }
        let info = modules.first { $0.id == "layouts" }
        XCTAssertEqual(info?.enabled, false, "saving the settings does not switch it on")
        XCTAssertEqual(info?.running, false)
        front(editor)
        XCTAssertEqual(layouts.selections, [])
        XCTAssertFalse(layouts.isObserved)
        XCTAssertEqual(layouts.observes, 0)
        turn(on: true)
        XCTAssertTrue(layouts.isObserved)
        XCTAssertEqual(layouts.selections, [], "the app in front did not come to the front")
        front(chat)
        XCTAssertEqual(layouts.current, three)
    }

    func testAListedAppGetsItsLayoutOnceAndAHandSwitchStaysUntilItComesAgain() {
        start(settings: listed)
        front(editor)
        XCTAssertEqual(layouts.current, two)
        layouts.userSelects(one)
        front(editor)
        XCTAssertEqual(layouts.current, one, "the same app again is not a new coming to the front")
        front(other)
        XCTAssertEqual(layouts.current, one, "all other apps: leave it as it is")
        front(editor)
        XCTAssertEqual(layouts.current, two)
    }

    func testAllOtherApps() {
        var settings = listed
        settings.otherApps = one
        start(settings: settings)
        front(editor)
        front(other)
        XCTAssertEqual(layouts.current, one)
    }

    func testALayoutThatIsGoneSwitchesNothingAndSaysNothingOnScreen() {
        var settings = LayoutModuleSettings(apps: [AppLayout(app: editor, layout: "test.gone")], otherApps: two)
        start(settings: settings)
        front(editor)
        XCTAssertEqual(layouts.selections, [], "not the choice for all other apps either")
        XCTAssertEqual(notices, [])
        guard case .layoutSettings(let state) = h.engine.execute(.getLayoutSettings, from: .ui) else { return XCTFail("state") }
        XCTAssertEqual(state.problems, [.layoutMissing(app: editor)])
        settings.apps = []
        save(settings)
        front(chat)
        XCTAssertEqual(layouts.current, two)
    }

    // MARK: - Remembering

    func testTheLastLayoutOfEachAppIsRememberedAndAListedAppComesFirst() {
        var settings = LayoutModuleSettings(apps: [AppLayout(app: editor, layout: two)], otherApps: one, remember: true)
        start(settings: settings)
        front(chat)
        layouts.userSelects(three)
        front(editor)
        XCTAssertEqual(layouts.current, two)
        layouts.userSelects(one)
        front(chat)
        XCTAssertEqual(layouts.current, three, "remembered")
        front(editor)
        XCTAssertEqual(layouts.current, two, "listed: always its own")
        front(other)
        XCTAssertEqual(layouts.current, one, "other had it when it was left")
        settings.remember = false
        save(settings)
        XCTAssertEqual(module.remembered, [:])
        front(chat)
        XCTAssertEqual(layouts.current, one)
    }

    func testTheOrderOfTheTwoNotificationsDoesNotMatter() {
        start(settings: LayoutModuleSettings(otherApps: one, remember: true))
        front(chat)
        // The hand switch in chat is told only after the editor came to the front.
        layouts.selectsSilently(three)
        front(editor)
        XCTAssertEqual(layouts.current, one)
        layouts.notify()
        front(chat)
        XCTAssertEqual(layouts.current, three, "chat had it")
        XCTAssertEqual(module.remembered[editor], one, "not the late change of chat")
        // And told before.
        layouts.userSelects(two)
        front(editor)
        XCTAssertEqual(module.remembered[chat], two)
    }

    func testASwitchStillUnderWayIsNotRememberedAsTheUsersChoiceAndTheNewestWins() {
        start(settings: LayoutModuleSettings(apps: [AppLayout(app: editor, layout: two), AppLayout(app: chat, layout: one)],
                                             remember: true))
        front(chat)
        layouts.late = true
        front(editor)
        // Back before macOS showed the editor's layout.
        front(chat)
        XCTAssertNil(module.remembered[editor], "it never had what was selected before")
        turnMain()
        turnMain()
        XCTAssertEqual(layouts.current, one, "chat is in front: its layout, not the late one of the editor")
        XCTAssertEqual(notices, [])
    }

    func testStoppingForgets() {
        start(settings: LayoutModuleSettings(remember: true))
        front(chat)
        front(editor)
        XCTAssertFalse(module.remembered.isEmpty)
        turn(on: false)
        XCTAssertTrue(module.remembered.isEmpty)
        XCTAssertFalse(layouts.isObserved)
        XCTAssertEqual(labels.last, .closed)
        turn(on: true)
        XCTAssertTrue(module.remembered.isEmpty)
    }

    // MARK: - Fail open

    func testNothingIsSwitchedWhilePausedSecureOwnOrExcluded() {
        var settings = listed
        settings.remember = true
        start(settings: settings)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        front(editor)
        front(chat)
        XCTAssertEqual(layouts.selections, [])
        XCTAssertEqual(module.remembered, [:])
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        secure.set(true)
        front(editor)
        front(chat)
        XCTAssertEqual(layouts.selections, [], "Secure Input")
        XCTAssertEqual(module.remembered, [:])
        secure.set(false)
        let own = Bundle.main.bundleIdentifier
        XCTAssertNotNil(own)
        front(own)
        XCTAssertEqual(layouts.selections, [])
        front(editor)
        XCTAssertEqual(layouts.current, two)
        XCTAssertNil(module.remembered[own ?? ""], "Dexterity's own windows are not remembered")
        front(nil)
        XCTAssertEqual(layouts.selections, [two])
    }

    func testAnExcludedAppGetsNothingIsNotRememberedAndShowsNoLabel() {
        start()
        var app = h.store.loadSettings()
        app.excludedApps = [editor]
        XCTAssertTrue(h.store.save(app))
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        var settings = listed
        settings.remember = true
        save(settings)
        labels = []
        front(editor)
        XCTAssertEqual(layouts.selections, [])
        layouts.userSelects(one)
        layouts.userSelects(two)
        XCTAssertEqual(shown, [])
        front(chat)
        XCTAssertNil(module.remembered[editor])
        XCTAssertEqual(layouts.current, three, "the next app gets its own")
    }

    /// Settings read the file again: the revision they follow counts up.
    func testAFileChangedOutsideIsToldToTheWindows() throws {
        start(settings: listed)
        let before = h.engine.status.keyRemapsRevision
        var settings = ModuleSettings(enabled: true)
        LayoutModuleSettings(otherApps: two).write(into: &settings)
        try JSONEncoder().encode(settings).write(to: h.store.modulesDirectory.appendingPathComponent("layouts.json"))
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertNotEqual(h.engine.status.keyRemapsRevision, before)
        let after = h.engine.status.keyRemapsRevision
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(h.engine.status.keyRemapsRevision, after, "nothing changed")
    }

    // MARK: - The switcher

    /// A second switch that is refused must not make the first one forgotten.
    func testARefusedSwitchLeavesTheOneUnderWay() {
        layouts.late = true
        layouts.silent = true
        let switcher = LayoutSwitcher(layouts)
        var later: [() -> Void] = []
        switcher.later = { later.append($0) }
        var seen: [String] = []
        switcher.follow { seen.append($0) }
        switcher.perform(.chosen(id: two)) { XCTFail("\($0)") }
        var problems: [LayoutSwitcher.Problem] = []
        switcher.perform(.chosen(id: "test.gone")) { problems.append($0) }
        XCTAssertEqual(problems, [.notAvailable])
        turnMain()
        later.forEach { $0() }
        XCTAssertEqual(seen, [two])
        // Settled: asking for what is selected does nothing.
        switcher.perform(.chosen(id: two)) { XCTFail("\($0)") }
        XCTAssertEqual(layouts.selections, [two])
    }

    func testARangeNoTextHasIsNotAdded() {
        XCTAssertEqual(AXCaretReader.caretLocation(of: CFRange(location: 3, length: 4)), 7)
        XCTAssertNil(AXCaretReader.caretLocation(of: CFRange(location: .max, length: 1)))
        XCTAssertNil(AXCaretReader.caretLocation(of: CFRange(location: 1, length: .max)))
        XCTAssertNil(AXCaretReader.caretLocation(of: CFRange(location: -1, length: 0)))
        XCTAssertNil(AXCaretReader.caretLocation(of: CFRange(location: .min, length: -1)))
    }

    func testSleepStopsSwitchingAndTheLabelAndWakeBringsThemBack() {
        start(settings: listed)
        let center = NSWorkspace.shared.notificationCenter
        caret.holds = true
        layouts.userSelects(two)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        turnMain()
        XCTAssertEqual(labels.last, .closed)
        caret.answer()
        caret.answerStale()
        XCTAssertEqual(shown, [], "an answer after sleep shows nothing")
        front(chat)
        layouts.userSelects(one)
        XCTAssertEqual(layouts.selections, [])
        XCTAssertEqual(shown, [])
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        turnMain()
        front(editor)
        XCTAssertEqual(layouts.current, two)
    }

    func testPauseDropsTheLabel() {
        start()
        caret.holds = true
        layouts.userSelects(two)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(labels.last, .closed)
        caret.answer()
        caret.answerStale()
        layouts.userSelects(one)
        XCTAssertEqual(shown, [])
    }

    func testQuitStopsIt() {
        start(settings: listed)
        h.engine.stop()
        XCTAssertFalse(module.isRunning)
        XCTAssertFalse(layouts.isObserved)
        front(editor)
        XCTAssertEqual(layouts.selections, [])
    }

    func testAReloadTakesTheNewSettingsAndCanSwitchItOff() throws {
        start(settings: listed)
        let url = h.store.modulesDirectory.appendingPathComponent("layouts.json")
        var settings = ModuleSettings(enabled: true)
        LayoutModuleSettings(apps: [AppLayout(app: editor, layout: three)]).write(into: &settings)
        try JSONEncoder().encode(settings).write(to: url)
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        front(editor)
        XCTAssertEqual(layouts.current, three)
        settings.enabled = false
        try JSONEncoder().encode(settings).write(to: url)
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertFalse(module.isRunning)
        XCTAssertFalse(layouts.isObserved)
        front(chat)
        XCTAssertEqual(layouts.current, three)
    }

    func testAChangedFileIsNotWrittenOver() throws {
        start(settings: listed)
        let url = h.store.modulesDirectory.appendingPathComponent("layouts.json")
        try writeText(#"{"enabled":true,"options":{}}"#, to: url)
        guard case .failed = h.engine.execute(.saveLayoutSettings(settings: LayoutModuleSettings(otherApps: one)), from: .ui) else {
            return XCTFail("saved over a change from outside")
        }
        guard case .layoutSettings(let state) = h.engine.execute(.getLayoutSettings, from: .ui) else { return XCTFail("state") }
        XCTAssertEqual(state.settings, LayoutModuleSettings())
    }

    func testOneObserverServesThePreviousHistoryToo() {
        start()
        XCTAssertEqual(layouts.observes, 1)
        let rule = Rule(name: "Back", trigger: .trackpadTap(fingers: 4),
                        actions: [.switchLayout(target: .previous)])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        XCTAssertEqual(layouts.observes, 1)
        turn(on: false)
        XCTAssertTrue(layouts.isObserved, "the rule still needs it")
        turn(on: true)
        XCTAssertEqual(layouts.observes, 1)
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        XCTAssertTrue(layouts.isObserved, "the module still needs it")
        turn(on: false)
        XCTAssertFalse(layouts.isObserved)
    }

    // MARK: - The label

    func testTheLabelAsksForTheTextCursorAndShowsOnlyTheNewestChange() {
        start()
        caret.holds = true
        layouts.userSelects(two)
        layouts.userSelects(three)
        XCTAssertEqual(caret.asked, 2)
        caret.answer(CaretAnswer(caret: CGRect(x: 1, y: 2, width: 0, height: 16), field: nil))
        XCTAssertEqual(shown, [LayoutLabel(text: "TH", place: .textCursor, caret: CGRect(x: 1, y: 2, width: 0, height: 16), seconds: 0.8)])
        caret.answerStale()
        XCTAssertEqual(shown.count, 1)
        layouts.notify()
        XCTAssertEqual(shown.count, 1, "nothing changed")
    }

    func testNoQuestionWithoutAccessibilityInAPasswordFieldOrForAnotherPlace() {
        start(trusted: false)
        layouts.userSelects(two)
        XCTAssertEqual(caret.asked, 0)
        XCTAssertEqual(shown.last?.place, .textCursor, "it goes to the pointer then")
        XCTAssertNil(shown.last?.caret)
        h.tearDown()
        labels = []
        start()
        secure.set(true)
        layouts.userSelects(three)
        XCTAssertEqual(caret.asked, 0)
        secure.set(false)
        save(LayoutModuleSettings(labelPlace: .middle, labelSeconds: 2))
        layouts.userSelects(one)
        XCTAssertEqual(caret.asked, 0)
        XCTAssertEqual(shown.last, LayoutLabel(text: "FI", place: .middle, seconds: 2))
        save(LayoutModuleSettings(labelPlace: .off))
        labels = []
        layouts.userSelects(two)
        XCTAssertEqual(shown, [])
    }

    func testTheSwitchForAnAppShowsTheLabelAndAnotherAppDropsAWaitingOne() {
        start(settings: listed)
        front(editor)
        XCTAssertEqual(shown.map(\.text), ["SE"])
        caret.holds = true
        layouts.userSelects(one)
        front(other)
        caret.answer()
        caret.answerStale()
        XCTAssertEqual(shown.count, 1)
    }

    // MARK: - Privacy

    func testNothingOfItReachesTheStatusOrTheLog() throws {
        start(settings: listed)
        _ = h.engine.execute(.getStatus, from: .ui)
        let before = h.engine.status
        front(editor)
        layouts.userSelects(one)
        _ = h.engine.execute(.getStatus, from: .ui)
        XCTAssertEqual(h.engine.status, before)
        XCTAssertEqual(Transport.mcp.decision(for: .getLayoutSettings), .deny)
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Keyboard/LayoutSettings.swift", "Sources/DexterityCore/Keyboard/LayoutLabelPlacement.swift",
                     "Sources/DexterityEngine/Modules/LayoutsModule.swift", "Sources/DexterityEngine/Input/CaretReader.swift",
                     "Sources/DexterityEngine/System/KeyboardLayouts.swift", "../App/Sources/LayoutLabel.swift",
                     "../App/Sources/LayoutSettingsViews.swift"] {
            let source = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump(", "kAXValueAttribute",
                         "kAXSelectedTextAttribute", "kAXStringForRange"] {
                XCTAssertFalse(source.contains(word), "\(file) has \(word)")
            }
        }
    }

    // MARK: - The reader

    func testTheReaderAsksOneAtATimeAndAnswersOnlyTheNewest() {
        let reader = AXCaretReader()
        let gate = DispatchSemaphore(value: 0)
        let asked = Atomic<[pid_t]>([])
        var pid: pid_t = 1
        reader.target = { pid }
        reader.ask = { asking in
            asked.set(asked.value + [asking])
            gate.wait()
            return CaretAnswer(caret: CGRect(x: CGFloat(asking), y: 0, width: 0, height: 10), field: nil)
        }
        var answers: [CGFloat] = []
        let last = expectation(description: "the newest")
        reader.read { _ in XCTFail("replaced") }
        pid = 2
        reader.read { _ in XCTFail("replaced") }
        pid = 3
        reader.read { answers.append($0.caret?.minX ?? -1); last.fulfill() }
        gate.signal()
        gate.signal()
        wait(for: [last], timeout: 10)
        XCTAssertEqual(answers, [3])
        XCTAssertEqual(asked.value, [1, 3], "the one in between is never asked")

        reader.read { _ in XCTFail("cancelled") }
        reader.cancel()
        gate.signal()
        let after = expectation(description: "after")
        reader.read { _ in after.fulfill() }
        gate.signal()
        wait(for: [after], timeout: 10)
    }
}

/// Asks nothing of this Mac. Answers at once, or when the test says.
final class FakeCaretReader: CaretReading {
    var holds = false
    private(set) var asked = 0
    private var pending: ((CaretAnswer) -> Void)?
    private var stale: ((CaretAnswer) -> Void)?

    func read(_ done: @escaping (CaretAnswer) -> Void) {
        asked += 1
        stale = pending
        if holds { pending = done } else { done(CaretAnswer()) }
    }

    func cancel() {
        if pending != nil { stale = pending }
        pending = nil
    }

    func answer(_ answer: CaretAnswer = CaretAnswer()) {
        pending?(answer)
        pending = nil
    }

    /// A reader that answers a question it was told to forget.
    func answerStale() { stale?(CaretAnswer()) }
}
