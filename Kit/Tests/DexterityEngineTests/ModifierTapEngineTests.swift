import XCTest
import DexterityCore
@testable import DexterityEngine

/// A modifier pressed alone and the switch of the keyboard layout with the keyboard module and the engine (#110, ADR-0055): a fake
/// tap, a fake mouse, fake layouts. No key is posted, nothing of this Mac is read and its layout is never switched.
final class ModifierTapEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private let poster = FakeKeyPoster()
    private let secure = Atomic(false)
    private let mouse = FakePointerActivity()
    private let layouts = FakeKeyboardLayouts()
    private var module: KeyboardModule!
    private var notices: [String] = []
    private let front = "test.front"
    private let right: UInt16 = 54
    private var clock: TimeInterval = 0
    /// The module's clock and the events' times: it moves only when `press` moves it, so a slow machine changes nothing.
    private let time = Atomic<TimeInterval>(1000)

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start() {
        let secure = self.secure, time = self.time
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster,
                                secureInputIsOn: { secure.value }, now: { time.value }, watchInterval: 0.02,
                                modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags }, pointerActivity: mouse)
        h = EngineHarness(keyboardModule: module, secureInput: { secure.value }, keyboardLayouts: layouts)
        h.engine.onShowHUD = { [weak self] in self?.notices.append($0) }
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
    }

    @discardableResult
    private func addRule(_ actions: [Action] = [.hideFrontApp], trigger: Trigger = .modifierTap(key: .rightCommand),
                         name: String = "Rule", file: StaticString = #filePath, line: UInt = #line) -> Rule {
        let rule = Rule(name: name, trigger: trigger, actions: actions)
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
        return rule
    }

    private func press(_ code: UInt16 = 54, down: Bool, after: TimeInterval = 0.05) {
        // `after` seconds since the event before, on the module's clock: the limit and the mouse check compare with it.
        time.set(time.value + after)
        clock = time.value
        let flags = down ? KeyFlags.flags(forModifierCode: code)! : []
        XCTAssertEqual(tap.deliver(KeyEvent(code: code, kind: .flagsChanged, flags: flags, time: clock)), .pass, "the key goes on as typed")
    }

    private func tapKey(_ code: UInt16 = 54) {
        press(code, down: true)
        press(code, down: false)
    }

    /// Whether the last press ran the rule: the recorded handler's actions, after the actions queue is done.
    private func ran() -> Bool {
        h.drainActions()
        return !h.handler.take().isEmpty
    }

    private func settle() { h.drainActions() }

    // MARK: - The trigger

    func testARuleArmsTheTapAndAPressAloneRunsIt() {
        start()
        XCTAssertFalse(tap.isArmed)
        let rule = addRule()
        XCTAssertTrue(tap.isArmed)
        tapKey()
        XCTAssertTrue(ran())
        tapKey(55)
        XCTAssertFalse(ran(), "the other side")
        XCTAssertEqual(mouse.asked, 1)
        XCTAssertEqual(poster.codes, [])
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok)
        XCTAssertFalse(tap.isArmed)
    }

    func testTheMouseAndSecureInputCancelAndNothingKnownMeansNo() {
        start()
        addRule()
        mouse.quiet = 0
        tapKey()
        XCTAssertFalse(ran(), "a button is down, or a click just now")
        mouse.quiet = 0.08
        tapKey()
        XCTAssertFalse(ran(), "a click or scroll since the key went down")
        mouse.quiet = nil
        tapKey()
        XCTAssertFalse(ran(), "unknown")
        mouse.quiet = 100
        secure.set(true)
        tapKey()
        XCTAssertFalse(ran(), "macOS hides the letters typed with the modifier then")
        secure.set(false)
        tapKey()
        XCTAssertTrue(ran())
    }

    func testOtherKeysTooLongPausedSleepExclusionsAndOwnWindows() {
        start()
        addRule()
        press(down: true)
        _ = tap.deliver(KeyEvent(code: 8, kind: .down, flags: KeyFlags.flags(forModifierCode: right)!, time: clock))
        _ = tap.deliver(.up(8, at: clock))
        press(down: false)
        XCTAssertFalse(ran(), "⌘C")
        press(down: true)
        press(down: false, after: 0.5)
        XCTAssertFalse(ran(), "held too long")

        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        tapKey()
        XCTAssertFalse(ran(), "paused")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)

        // A pause between the down and the up ends the press.
        press(down: true)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        settle()
        press(down: false)
        XCTAssertFalse(ran(), "paused in between")

        press(down: true)
        tap.disable()
        press(down: false)
        XCTAssertFalse(ran(), "macOS disabled the tap in between")

        h.engine.frontApp.bundleID.set(nil)
        tapKey()
        XCTAssertFalse(ran(), "an unknown app in front")
        h.engine.frontApp.bundleID.set(front)
        tapKey()
        XCTAssertTrue(ran())
    }

    func testTheLimitIsASettingAndSurvivesASave() {
        start()
        addRule()
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(modifierTapLimit: 0.6)), from: .ui), .ok)
        h.engine.frontApp.bundleID.set(front)
        press(down: true)
        press(down: false, after: 0.45)
        XCTAssertTrue(ran())
    }

    // MARK: - The action

    private func switchRule(_ target: KeyboardLayoutTarget, name: String = "Rule") {
        addRule([.switchLayout(target: target)], name: name)
    }

    func testSwitchingToAChosenLayout() {
        start()
        switchRule(.chosen(id: "test.two"))
        tapKey()
        settle()
        XCTAssertEqual(layouts.current, "test.two")
        XCTAssertEqual(notices, [])
        tapKey()
        settle()
        XCTAssertEqual(layouts.selections, ["test.two"], "it is selected already")
        XCTAssertFalse(layouts.isObserved, "only 'previous' needs the changes")
    }

    func testNextWrapsAndAMissingOrRefusedLayoutSaysSoShortly() {
        start()
        switchRule(.next)
        for expected in ["test.two", "test.three", "test.one"] {
            tapKey()
            settle()
            XCTAssertEqual(layouts.current, expected)
        }
        layouts.refuses = true
        tapKey()
        settle()
        XCTAssertEqual(notices, [LayoutSwitcher.Problem.failed.message], "macOS refused")
        layouts.refuses = false
        layouts.ignores = true
        tapKey()
        settle()
        XCTAssertEqual(notices.count, 2, "read back: it did not happen")
    }

    func testAChosenLayoutThatIsGone() {
        start()
        switchRule(.chosen(id: "test.gone"))
        tapKey()
        settle()
        XCTAssertEqual(notices, [LayoutSwitcher.Problem.notAvailable.message])
        XCTAssertEqual(layouts.selections, [], "nothing is enabled or added")
    }

    func testPreviousFollowsTheUsersOwnSwitchesOnlyWhileARuleNeedsIt() {
        start()
        XCTAssertFalse(layouts.isObserved)
        switchRule(.previous)
        XCTAssertTrue(layouts.isObserved)
        tapKey()
        settle()
        XCTAssertEqual(notices, [LayoutSwitcher.Problem.noPrevious.message], "nothing changed yet")
        layouts.userSelects("test.three")
        tapKey()
        settle()
        XCTAssertEqual(layouts.current, "test.one")
        tapKey()
        settle()
        XCTAssertEqual(layouts.current, "test.three", "and back")
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertFalse(layouts.isObserved, "a stopped module observes nothing")
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true), from: .ui), .ok)
        XCTAssertTrue(layouts.isObserved)
        h.engine.stop()
        XCTAssertFalse(layouts.isObserved)
    }

    func testNothingSwitchesWhileItMayNot() {
        start()
        let actions = Command.runActions(actions: [.switchLayout(target: .next)])
        func tried(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
            _ = h.engine.execute(actions, from: .ui)
            settle()
            XCTAssertEqual(layouts.selections, [], what, file: file, line: line)
        }
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        tried("paused")
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        secure.set(true)
        tried("Secure Input")
        secure.set(false)
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        if Bundle.main.bundleIdentifier != nil { tried("Dexterity's own window") }
        h.engine.frontApp.bundleID.set(front)
        _ = h.engine.execute(actions, from: .ui)
        settle()
        XCTAssertEqual(layouts.selections, ["test.two"])
    }

    func testWhichLayoutIsNeverInTheStatus() {
        start()
        switchRule(.chosen(id: "test.two"), name: "To Second Layout")
        tapKey()
        settle()
        XCTAssertEqual(layouts.current, "test.two")
        let status = h.engine.status
        XCTAssertEqual(status.lastEvent, Trigger.modifierTap(key: .rightCommand).title, "the rule's name may name the layout")
        let text = String(decoding: (try? JSONEncoder().encode(status)) ?? Data(), as: UTF8.self)
        for word in ["test.two", "Second Layout"] { XCTAssertFalse(text.contains(word), word) }
    }

    func testOnlyTheAppListsTheLayouts() {
        start()
        guard case .keyboardLayouts(let list) = h.engine.execute(.listKeyboardLayouts, from: .ui) else { return XCTFail() }
        XCTAssertEqual(list.map(\.id), ["test.one", "test.two", "test.three"])
        guard case .denied = h.engine.execute(.listKeyboardLayouts, from: .http) else { return XCTFail() }
    }
}

final class FakePointerActivity: PointerActivityReading, @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval? = 100
    private var count = 0

    var quiet: TimeInterval? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); defer { lock.unlock() }; value = newValue }
    }
    var asked: Int { lock.lock(); defer { lock.unlock() }; return count }

    func isKeyDown(_ code: UInt16) -> Bool { true }

    func secondsSinceActivity() -> TimeInterval? {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return value
    }
}

/// Three made-up layouts in memory. Main thread, as the real ones.
final class FakeKeyboardLayouts: KeyboardLayoutSwitching {
    var list = [KeyboardLayoutInfo(id: "test.one", name: "First Layout"), KeyboardLayoutInfo(id: "test.two", name: "Second Layout"),
                KeyboardLayoutInfo(id: "test.three", name: "Third Layout", composes: true)]
    private(set) var current = "test.one"
    private(set) var selections: [String] = []
    var refuses = false
    /// Says yes and changes nothing.
    var ignores = false
    /// Says yes and changes one main turn later, as a slow input source would.
    var late = false
    /// A late change tells no one.
    var silent = false
    private var changed: (() -> Void)?
    var isObserved: Bool { changed != nil }

    func layouts() -> [KeyboardLayoutInfo] { list }
    func currentID() -> String? { current }

    func select(id: String) -> Bool {
        XCTAssertTrue(Thread.isMainThread)
        guard !refuses else { return false }
        selections.append(id)
        if late {
            DispatchQueue.main.async {
                self.current = id
                if !self.silent { self.changed?() }
            }
        } else if !ignores {
            current = id
            changed?()
        }
        return true
    }

    func userSelects(_ id: String) {
        current = id
        changed?()
    }

    /// How often an observer was added.
    private(set) var observes = 0
    /// Changes the selection and tells no one yet (the notification is still to come).
    func selectsSilently(_ id: String) { current = id }
    func notify() { changed?() }

    func observe(_ changed: @escaping () -> Void) {
        observes += 1
        self.changed = changed
    }
    func stopObserving() { changed = nil }
}
