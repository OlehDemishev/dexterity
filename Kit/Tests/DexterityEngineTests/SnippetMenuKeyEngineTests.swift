import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// The "Show snippets" panel next to the key engine (#109 with #104 to #107): while it is open no rule runs on any of the
/// engine's paths, and what Hyper, a tap-hold key or a layer held down when it opened is let go. The engine's watch is set
/// far away, so a release can only come from the panel opening. Fakes only. Key codes are the keyboard's.
final class SnippetMenuKeyEngineTests: XCTestCase {
    private var t: TypingHarness!
    private var states: [SnippetMenuState] = []
    private var huds: [String] = []

    private let a: UInt16 = 0, h: UInt16 = 4, j: UInt16 = 38, k: UInt16 = 40, w: UInt16 = 13, x: UInt16 = 7
    private let space: UInt16 = 49, f18: UInt16 = 79, down: UInt16 = 125

    override func setUp() {
        super.setUp()
        t = TypingHarness(watchInterval: 30)
        states = []
        huds = []
        t.h.engine.onSnippetMenu = { [unowned self] state in states.append(state) }
        t.h.engine.onShowHUD = { [unowned self] text in huds.append(text) }
        t.execute(.saveHyperSuper(settings: HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .capsLock))))
        t.execute(.saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])])))
        t.execute(.saveLayers(settings: LayerSettings(layers: [Layer(key: "space", tap: .escape,
                                                                      remaps: [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "down")])],
                                                      holdTime: 0.1)))
        rule("hyper", .keyboardShortcut(combo: KeyCombo(key: "w", modifiers: [.ctrl, .opt, .shift, .cmd])))
        rule("plain", .keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd])))
        rule("chord", .keyChord(keys: ["k", "x"]))
        rule("twice", .keyDoublePress(key: "x"))
        t.front()
        XCTAssertTrue(t.h.engine.hidRemaps.waitUntilIdle(timeout: 5))
    }

    override func tearDown() {
        t.tearDown()
        t = nil
        super.tearDown()
    }

    private func rule(_ name: String, _ trigger: Trigger, _ action: Action? = nil) {
        t.execute(.upsertRule(rule: Rule(name: name, trigger: trigger, actions: [action ?? .showHUD(text: name)])))
    }

    private var isOpen: Bool {
        if case .open? = states.last { return true }
        return false
    }

    private func open(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(t.h.engine.execute(.runActions(actions: [.showSnippets]), from: .ui), .ok)
        waitOpen(file: file, line: line)
    }

    private func waitOpen(file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(2)
        while !isOpen, Date() < end { t.pump(0.005) }
        XCTAssertTrue(isOpen, "the panel did not open", file: file, line: line)
    }

    private var held: Int { t.module.heldKeyCount }

    /// Every way a rule can be run from the keyboard here.
    private func pressEveryRule() {
        // Hyper and W.
        t.down(f18)
        t.press(w, "w")
        t.up(f18)
        t.pump(0.05)
        t.press(k, "k", flags: .maskCommand)
        t.pump(0.05)
        // Keys together.
        t.down(k, "k")
        t.down(x, "x")
        t.up(k)
        t.up(x)
        t.pump(0.6)
        // One key twice.
        t.press(x, "x")
        t.press(x, "x")
        t.pump(0.6)
    }

    func testNoRuleRunsOnAnyPathWhileThePanelIsOpen() {
        open()
        pressEveryRule()
        XCTAssertEqual(huds, [])
        XCTAssertEqual(held, 0)
        // The layer and the tap-hold key hold nothing back either: what is typed goes to the panel as typed.
        t.world.before = ""
        t.down(space, " ")
        t.press(h, "h")
        t.up(space)
        t.down(a, "a")
        t.press(j, "j")
        t.up(a)
        t.pump(0.05)
        XCTAssertEqual(t.world.text, " haj")
        XCTAssertEqual(held, 0)
        XCTAssertTrue(isOpen)
    }

    /// An app that comes to the front on this Mac during a test changes nothing in it; the real engine follows it.
    func testOnlyTheRealEngineFollowsTheAppsUsedOnThisMac() {
        let real = FrontAppTracker(), before = t.h.engine.frontApp.activations.value
        open()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        t.pump(0.05)
        XCTAssertTrue(isOpen)
        XCTAssertEqual(t.h.engine.frontApp.activations.value, before)
        XCTAssertGreaterThan(real.activations.value, 0)
        let app = EngineDependencies(makeModules: { [] }, makeActionHandlers: { _ in [] }, isAccessibilityTrusted: { false },
                                     requestAccessibility: {}, loginItem: FakeLoginItem())
        XCTAssertTrue(app.followsFrontApp, "what the app itself uses")
    }

    /// The control: the same presses do run the rules once it is closed.
    func testTheSameRulesRunOnceItIsClosed() {
        open()
        guard case .open(let session, _)? = states.last else { return XCTFail("no panel") }
        t.execute(.closeSnippetMenu(session: session))
        t.pump(0.05)
        pressEveryRule()
        XCTAssertEqual(Set(huds), ["hyper", "plain", "chord", "twice"])
    }

    private func assertLetGo(holding count: Int, _ file: StaticString = #filePath, _ line: UInt = #line) {
        XCTAssertEqual(held, count, "not held before the panel opened", file: file, line: line)
        open(file: file, line: line)
        XCTAssertEqual(held, 0, "a key stayed down when the panel opened", file: file, line: line)
    }

    func testWhatHyperHoldsIsLetGoWhenThePanelOpens() {
        t.down(f18)
        t.down(h, "h")
        assertLetGo(holding: 4)
        XCTAssertEqual(Array(t.poster.codes.suffix(4)).map { $0.last }, ["u", "u", "u", "u"])
        t.up(h)
        t.up(f18)
        XCTAssertEqual(held, 0)
    }

    func testWhatATapHoldKeyHoldsIsLetGoWhenThePanelOpens() {
        t.down(a, "a")
        t.press(k, "k")
        assertLetGo(holding: 1)
        t.up(a)
        XCTAssertEqual(held, 0)
    }

    func testAKeyALayerHoldsIsLetGoWhenThePanelOpens() {
        t.down(space, " ")
        t.press(h, "h")
        t.down(j, "j")
        assertLetGo(holding: 1)
        // An end posts its ups itself, not through the tap.
        XCTAssertEqual(t.poster.codes.last, "\(down)u", "the mapped key stayed down in the app")
        t.up(j)
        t.up(space)
        XCTAssertEqual(held, 0)
    }

    /// "Show snippets" bound to a Hyper shortcut: the panel opens while Hyper is still held, and nothing of it stays down.
    func testAHyperShortcutOpensItAndHyperIsLetGo() {
        rule("panel", .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.ctrl, .opt, .shift, .cmd])), .showSnippets)
        t.down(f18)
        t.press(j, "j")
        waitOpen()
        XCTAssertEqual(held, 0)
        t.up(f18)
        XCTAssertEqual(held, 0)
    }

    // MARK: - The held shortcut that opened it

    private func panelRule(_ modifiers: [KeyModifier]) {
        rule("panel", .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: modifiers)), .showSnippets)
    }

    /// Repeats of the still-held key: none reaches the panel, whatever became of the modifiers when it opened.
    private func assertNoRepeatReachesThePanel(flags: CGEventFlags = [], file: StaticString = #filePath, line: UInt = #line) {
        waitOpen(file: file, line: line)
        t.pump(0.05)
        let seen = t.world.log.count
        for _ in 0..<3 { t.down(j, "j", flags: flags, isRepeat: true) }
        t.pump(0.05)
        XCTAssertEqual(t.world.log.count, seen, "a repeat was typed into the search", file: file, line: line)
    }

    func testRepeatsOfAHyperShortcutDoNotReachThePanel() {
        panelRule([.ctrl, .opt, .shift, .cmd])
        t.down(f18)
        t.down(j, "j")
        assertNoRepeatReachesThePanel()
        t.up(j)
        t.up(f18)
    }

    func testRepeatsOfATapHoldShortcutDoNotReachThePanel() {
        panelRule([.cmd])
        t.down(a, "a")
        t.pump(0.6)
        t.down(j, "j")
        assertNoRepeatReachesThePanel()
        t.up(j)
        t.up(a)
    }

    /// A new press of the same key is decided again: its repeats go on as before.
    func testANewPressOfTheSameKeyRepeatsAsBefore() {
        panelRule([.cmd])
        t.down(j, "j", flags: .maskCommand)
        assertNoRepeatReachesThePanel(flags: .maskCommand)
        t.up(j)
        for lostUp in [false, true] {
            let seen = t.world.log.count
            t.down(j, "j")
            for _ in 0..<3 { t.down(j, "j", isRepeat: true) }
            XCTAssertEqual(t.world.log.count, seen + 4, "a plain press and its repeats, up lost: \(lostUp)")
            t.up(j)
            guard !lostUp else { break }
            // The same again with the shortcut's up never seen.
            t.down(j, "j", flags: .maskCommand)
            t.pump(0.05)
        }
    }
}
