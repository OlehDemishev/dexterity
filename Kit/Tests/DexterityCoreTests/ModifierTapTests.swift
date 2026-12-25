import XCTest
@testable import DexterityCore

/// "A modifier pressed alone" and "Switch keyboard layout" (#110, ADR-0055): the observer, the formats, the editor, the privacy of
/// layout names. Key codes: 54 and 55 right and left Command, 56 and 60 the Shifts, 63 Fn, 57 Caps Lock, 8 an ordinary key.
final class ModifierTapTests: XCTestCase {
    private let right = ModifierTapKey.rightCommand

    private func watcher(_ key: ModifierTapKey = .rightCommand, limit: TimeInterval = 0.3) -> ModifierTapWatcher {
        ModifierTapWatcher(key: key, limit: limit, trigger: .modifierTap(key: key))
    }

    private func change(_ code: UInt16, _ flags: KeyFlags, at time: TimeInterval) -> KeyEvent {
        KeyEvent(code: code, kind: .flagsChanged, flags: flags, time: time)
    }

    private func down(_ code: UInt16 = 54, at time: TimeInterval, adding: KeyFlags = []) -> KeyEvent {
        change(code, KeyFlags.flags(forModifierCode: code)!.union(adding), at: time)
    }

    private func up(_ code: UInt16 = 54, at time: TimeInterval, keeping: KeyFlags = []) -> KeyEvent {
        change(code, keeping, at: time)
    }

    /// Whether the events end with a press that counts.
    private func fires(_ events: [KeyEvent], _ watcher: ModifierTapWatcher? = nil, holds: Bool = false) -> Bool {
        var watcher = watcher ?? self.watcher()
        var result = false
        for event in events { result = watcher.see(event, dexterityHolds: holds) != nil }
        return result
    }

    // MARK: - The observer

    func testAQuickPressAloneCounts() {
        var watcher = watcher()
        XCTAssertNil(watcher.see(down(at: 1), dexterityHolds: false))
        XCTAssertEqual(watcher.see(up(at: 1.3), dexterityHolds: false), 1, "the time it went down")
        XCTAssertFalse(fires([down(at: 1), up(at: 1.31)]))
        XCTAssertTrue(fires([down(at: 1), up(at: 1.5)], self.watcher(limit: 0.6)))
        XCTAssertFalse(fires([down(at: 1), up(at: 1.2)], self.watcher(limit: 0.15)))
    }

    func testEveryKeyIsItsOwnSide() {
        for key in ModifierTapKey.allCases {
            XCTAssertTrue(fires([down(key.keyCode, at: 1), up(key.keyCode, at: 1.1)], watcher(key)), key.rawValue)
            for other in ModifierTapKey.allCases where other != key {
                XCTAssertFalse(fires([down(other.keyCode, at: 1), up(other.keyCode, at: 1.1)], watcher(key)), "\(key) \(other)")
            }
        }
        XCTAssertEqual(Set(ModifierTapKey.allCases.map(\.keyCode)).count, 8)
    }

    func testAnotherKeyCancels() {
        XCTAssertFalse(fires([down(at: 1), .down(8, at: 1.05, flags: .command), .up(8, at: 1.1), up(at: 1.15)]))
        XCTAssertFalse(fires([down(at: 1), .up(8, at: 1.05), up(at: 1.1)]), "a key let go")
        XCTAssertFalse(fires([down(at: 1), .down(8, at: 1.05, isRepeat: true), up(at: 1.1)]), "a repeat")
        // A key that was down already when the modifier went down.
        XCTAssertFalse(fires([.down(8, at: 0.9), down(at: 1), up(at: 1.1)]))
        XCTAssertTrue(fires([.down(8, at: 0.5), .up(8, at: 0.6), down(at: 1), up(at: 1.1)]))
        // Down longer ago than the memory and never seen up: the keyboard says which it is, a lost up or a key still held.
        XCTAssertFalse(fires([.down(8, at: 1), down(at: 4), up(at: 4.1)]), "not asked anyone: still down")
        var healed = watcher()
        var last: TimeInterval?
        for event in [KeyEvent.down(8, at: 1), down(at: 4), up(at: 4.1)] {
            last = healed.see(event, dexterityHolds: false) { _ in false }
        }
        XCTAssertNotNil(last, "its up was lost (a blind interval)")
    }

    func testAnotherModifierCancels() {
        let shift = KeyFlags.flags(forModifierCode: 56)!
        XCTAssertFalse(fires([down(at: 1, adding: shift), up(at: 1.1, keeping: shift)]), "held when it went down")
        XCTAssertFalse(fires([down(at: 1), change(56, shift.union(KeyFlags.flags(forModifierCode: 54)!), at: 1.02),
                              change(56, KeyFlags.flags(forModifierCode: 54)!, at: 1.05), up(at: 1.1)]), "pressed in between")
        XCTAssertFalse(fires([down(at: 1, adding: .function), up(at: 1.1, keeping: .function)]), "fn")
        XCTAssertFalse(fires([down(at: 1), change(63, KeyFlags.flags(forModifierCode: 54)!.union(.function), at: 1.05), up(at: 1.1)]))
        // Caps Lock that is merely on is no key held; pressing it in between is a key.
        XCTAssertTrue(fires([down(at: 1, adding: .capsLock), up(at: 1.1, keeping: .capsLock)]))
        XCTAssertFalse(fires([down(at: 1), change(57, KeyFlags.flags(forModifierCode: 54)!.union(.capsLock), at: 1.05), up(at: 1.1, keeping: .capsLock)]))
    }

    func testBothSidesOfOneModifierAreNotAlone() {
        let left = KeyFlags.flags(forModifierCode: 55)!
        let both = left.union(KeyFlags.flags(forModifierCode: 54)!)
        XCTAssertFalse(fires([down(55, at: 1), down(at: 1.02, adding: left), up(at: 1.1, keeping: left)]))
        XCTAssertFalse(fires([down(at: 1), change(55, both, at: 1.02), change(54, left, at: 1.05)]))
        XCTAssertFalse(fires([down(at: 1), change(55, both, at: 1.02), change(55, KeyFlags.flags(forModifierCode: 54)!, at: 1.05), up(at: 1.1)]))
    }

    func testTheSameKeyOfASecondKeyboardSpoilsThePress() {
        // Held on one keyboard, tapped on another: the flags still show it down after the other's up.
        XCTAssertFalse(fires([down(at: 1), down(at: 5), down(at: 5.1), up(at: 5.15)]))
        // An up that was never seen: the next press is spoiled, the one after counts.
        var watcher = watcher()
        _ = watcher.see(down(at: 1), dexterityHolds: false)
        _ = watcher.see(down(at: 3), dexterityHolds: false)
        XCTAssertNil(watcher.see(up(at: 3.1), dexterityHolds: false))
        _ = watcher.see(down(at: 4), dexterityHolds: false)
        XCTAssertNotNil(watcher.see(up(at: 4.1), dexterityHolds: false))
    }

    func testWhatDexterityHoldsAndAResetCancel() {
        XCTAssertFalse(fires([down(at: 1), up(at: 1.1)], holds: true))
        var watcher = watcher()
        XCTAssertNil(watcher.see(down(at: 1), dexterityHolds: false))
        watcher.reset()
        XCTAssertNil(watcher.see(up(at: 1.1), dexterityHolds: false), "an up without its down")
    }

    // MARK: - With the arbiter

    private func arbiter(mouse: @escaping (TimeInterval) -> Bool = { _ in true }) -> KeyArbiter {
        var arbiter = KeyArbiter(modifierTaps: [watcher()])
        arbiter.canFire = { _ in true }
        arbiter.modifierTapMayFire = mouse
        return arbiter
    }

    func testItHoldsNothingBackAndAsksAboutTheMouseOnlyWhenAllElseMatched() {
        var asked: [TimeInterval] = []
        var arbiter = arbiter(mouse: { asked.append($0); return true })
        XCTAssertTrue(arbiter.isArmed)
        XCTAssertEqual(arbiter.handle(down(at: 1)), .pass)
        XCTAssertEqual(asked, [], "not at the down")
        XCTAssertEqual(arbiter.handle(up(at: 1.1)), .pass)
        XCTAssertEqual(arbiter.takeTriggers(), [.modifierTap(key: right)])
        XCTAssertEqual(asked, [1])
        XCTAssertTrue(arbiter.isIdle)
        XCTAssertNil(arbiter.deadline)
        // Not asked when something else already said no.
        _ = arbiter.handle(down(at: 2))
        _ = arbiter.handle(.down(8, at: 2.05, flags: .command))
        _ = arbiter.handle(up(at: 2.1))
        XCTAssertEqual(asked, [1])
    }

    func testTheDefaultMouseAnswerIsNo() {
        var arbiter = KeyArbiter(modifierTaps: [watcher()])
        arbiter.canFire = { _ in true }
        _ = arbiter.handle(down(at: 1))
        _ = arbiter.handle(up(at: 1.1))
        XCTAssertEqual(arbiter.takeTriggers(), [])
    }

    func testAnEndKeysThatMayNotWaitAndARuleThatCannotRunForgetThePress() {
        var arbiter = arbiter()
        _ = arbiter.handle(down(at: 1))
        _ = arbiter.endAll()
        _ = arbiter.handle(up(at: 1.1))
        XCTAssertEqual(arbiter.takeTriggers(), [], "after an end")
        _ = arbiter.handle(down(at: 2))
        _ = arbiter.handle(.down(8, at: 2.02), canWait: false)
        _ = arbiter.handle(up(at: 2.1))
        XCTAssertEqual(arbiter.takeTriggers(), [], "a moment when keys may not wait")
        var can = false
        arbiter.canFire = { _ in can }
        _ = arbiter.handle(down(at: 3))
        can = true
        _ = arbiter.handle(up(at: 3.1))
        XCTAssertEqual(arbiter.takeTriggers(), [], "the rule could not run at the down")
    }

    func testTheSingleDoesNotWaitForADoublePress() {
        var arbiter = KeyArbiter(watchers: [ModifierDoublePressWatcher(modifier: .cmd, window: 0.3, trigger: .doublePress("command"))],
                                 modifierTaps: [watcher()])
        arbiter.canFire = { _ in true }
        arbiter.modifierTapMayFire = { _ in true }
        _ = arbiter.handle(down(at: 1))
        _ = arbiter.handle(up(at: 1.1))
        XCTAssertEqual(arbiter.takeTriggers(), [.modifierTap(key: right)], "at the first press")
        _ = arbiter.handle(down(at: 1.2))
        _ = arbiter.handle(up(at: 1.25))
        XCTAssertEqual(Set(arbiter.takeTriggers()), [.modifierTap(key: right), .doublePress("command")])
    }

    func testOneWatcherPerKeyWithARuleAndTheSettingsLimit() {
        let settings = KeyPressSettings(modifierTapLimit: 0.5)
        let taps = settings.modifierTaps(triggers: [.modifierTap(key: .leftShift), .modifierTap(key: .rightCommand), .doublePress("command")])
        XCTAssertEqual(taps.map(\.key), [.rightCommand, .leftShift])
        XCTAssertEqual(taps.map(\.limit), [0.5, 0.5])
        XCTAssertNotEqual(taps[0].id, KeyPressSettings().modifierTaps(triggers: [.modifierTap(key: .rightCommand)])[0].id,
                          "a changed limit arms again")
    }

    func testTheLimitSettingIsLenientAndClamped() throws {
        func read(_ json: String) throws -> Double {
            try JSONDecoder().decode(KeyPressSettings.self, from: Data(json.utf8)).modifierTapLimit
        }
        XCTAssertEqual(try read("{}"), 0.3)
        XCTAssertEqual(try read(#"{"modifierTapLimit":"long"}"#), 0.3)
        XCTAssertEqual(try read(#"{"modifierTapLimit":9}"#), 0.6)
        XCTAssertEqual(try read(#"{"modifierTapLimit":0}"#), 0.15)
        var options = ModuleSettings()
        KeyPressSettings().write(into: &options)
        XCTAssertNil(options.options[KeyPressSettings.optionKey], "the defaults leave no option")
        KeyPressSettings(modifierTapLimit: 0.4).write(into: &options)
        XCTAssertNotNil(options.options[KeyPressSettings.optionKey])
    }

    // MARK: - Formats

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func testTheTriggerAndTheActionAreWrittenAsTheDecisionSays() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func text<T: Encodable>(_ value: T) throws -> String { String(decoding: try encoder.encode(value), as: UTF8.self) }
        XCTAssertEqual(try text(Trigger.modifierTap(key: .rightCommand)), #"{"modifierTap":{"key":"right_command"}}"#)
        XCTAssertEqual(decode(Trigger.self, #"{"modifierTap":{"key":"left_shift"}}"#), .modifierTap(key: .leftShift))
        XCTAssertNil(decode(Trigger.self, #"{"modifierTap":{"key":"middle_command"}}"#))
        XCTAssertNil(decode(Trigger.self, #"{"modifierTap":{}}"#))
        for (action, json) in [(Action.switchLayout(target: .next), #"{"switchLayout":{"to":"next"}}"#),
                               (.switchLayout(target: .previous), #"{"switchLayout":{"to":"previous"}}"#),
                               (.switchLayout(target: .chosen(id: "test.layout.one")), #"{"switchLayout":{"id":"test.layout.one"}}"#)] {
            XCTAssertEqual(try text(action), json)
            XCTAssertEqual(decode(Action.self, json), action)
        }
        for bad in [#"{"switchLayout":{}}"#, #"{"switchLayout":{"to":"first"}}"#, #"{"switchLayout":{"id":""}}"#,
                    #"{"switchLayout":{"id":"a","to":"next"}}"#] {
            XCTAssertNil(decode(Action.self, bad), bad)
        }
        XCTAssertFalse(Action.switchLayout(target: .chosen(id: "")).canBeStored)
    }

    func testAnUnknownKeyIsKeptAndNeverRun() throws {
        let json = #"{"schemaVersion":1,"profile":"p","rules":[{"name":"x","trigger":{"modifierTap":{"key":"hyper"}},"actions":[{"hideFrontApp":{}}]}]}"#
        let file = try JSONDecoder().decode(RuleFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.rules, [])
        XCTAssertEqual(file.unreadableRules.count, 1)
    }

    func testConditionsGoAroundTheTriggerLikeAnyOther() throws {
        let rule = Rule(name: "x", trigger: .modifierTap(key: .rightOption), actions: [.switchLayout(target: .next)],
                        conditions: [RuleCondition(variable: "mode", value: "on")])
        let data = try JSONEncoder().encode(rule)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""conditional""#))
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: data), rule)
    }

    // MARK: - Approval

    func testItNeedsNoApprovalAndItsFingerprintsArePinned() {
        let plain = Rule(name: "p", trigger: .modifierTap(key: .rightCommand), actions: [.switchLayout(target: .chosen(id: "test.layout.one"))])
        XCTAssertFalse(plain.needsApproval)
        func print_(_ trigger: Trigger, _ target: KeyboardLayoutTarget) -> String {
            Rule(name: "p", trigger: trigger, actions: [.runShell(command: "true"), .switchLayout(target: target)]).fingerprint.value
        }
        let prints = [print_(.modifierTap(key: .rightCommand), .next), print_(.modifierTap(key: .leftCommand), .next),
                      print_(.modifierTap(key: .rightCommand), .previous), print_(.modifierTap(key: .rightCommand), .chosen(id: "next")),
                      print_(.modifierTap(key: .rightCommand), .chosen(id: "previous"))]
        XCTAssertEqual(Set(prints).count, prints.count)
        XCTAssertEqual(prints, Self.pinned)
    }

    private static let pinned = [
        "v1:ce3061bc94c4e48095c20321ebcdfacf7db23634a2d09c0edea165781dd33a6a",
        "v1:c9b178b41003e072d869b37f851ef13f5f91a10e46f7f1b5f78f75d4a36b395b",
        "v1:74cdf3f30d4c9baf3a88ef04f7ecf4ef711502e52a8e65e4e3388399e7c90725",
        "v1:f544cbe0532b1fe02a9fb8a2c3181803fd8b1345bd769c7960a65ed0bb48ba64",
        "v1:57448c54634a1ce2f41799132138d79ea4199faa76a42cb8e4367ab136971510"
    ]

    // MARK: - Outside, history, privacy

    func testFromOutsideSwitchingALayoutIsAChange() {
        let command = Command.runActions(actions: [.switchLayout(target: .next)])
        XCTAssertEqual(command.risk, .modify)
        XCTAssertEqual(Transport.url.decision(for: command), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: command), .confirm)
        XCTAssertEqual(Command.listKeyboardLayouts.risk, .read)
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertEqual(transport.decision(for: .listKeyboardLayouts), .deny)
        }
    }

    func testThePreviousAndTheNextLayout() {
        var history = KeyboardLayoutHistory()
        XCTAssertNil(history.previous)
        history.note("a")
        history.note("a")
        history.note(nil)
        XCTAssertNil(history.previous, "one layout seen: there is no previous one")
        history.note("b")
        XCTAssertEqual(history.previous, "a")
        XCTAssertEqual(history.current, "b")
        let list = ["a", "b", "c"].map { KeyboardLayoutInfo(id: $0, name: $0) }
        XCTAssertEqual(KeyboardLayoutHistory.next(after: "a", in: list), "b")
        XCTAssertEqual(KeyboardLayoutHistory.next(after: "c", in: list), "a")
        XCTAssertEqual(KeyboardLayoutHistory.next(after: "unknown", in: list), "a")
        XCTAssertNil(KeyboardLayoutHistory.next(after: "a", in: [list[0]]))
        XCTAssertNil(KeyboardLayoutHistory.next(after: "a", in: []))
    }

    /// ADR-0055 point 9: the files that see which layouts are used write nothing anywhere.
    func testTheLayoutFilesDoNotLog() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Keyboard/KeyboardLayouts.swift", "Sources/DexterityCore/Keyboard/ModifierTap.swift",
                     "Sources/DexterityEngine/System/KeyboardLayouts.swift", "Sources/DexterityEngine/Input/PointerActivity.swift"] {
            let source = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
                XCTAssertFalse(source.contains(word), "\(file) uses \(word)")
            }
        }
    }

    // MARK: - Titles, search, sentence, warnings

    func testTitlesNeverNameALayout() {
        let action = Action.switchLayout(target: .chosen(id: "test.layout.secret"))
        XCTAssertFalse(action.title.contains("secret"))
        let rule = Rule(name: "", trigger: .modifierTap(key: .rightCommand), actions: [action])
        XCTAssertFalse(rule.sentence.contains("secret"))
        XCTAssertFalse(Command.upsertRule(rule: rule).summary.contains("secret"))
        let shown = RuleSentence(RuleDraft(rule: rule), layouts: [KeyboardLayoutInfo(id: "test.layout.secret", name: "Test Layout")])
        XCTAssertTrue(shown.actions.contains("Test Layout"), "the screen shows macOS's name")
    }

    func testTheCatalogsAndTheShortcutList() {
        XCTAssertEqual(TriggerCatalog.listedTrackpadTriggers.filter { $0.modifierTapKey != nil }.count, 1, "one entry, the key is picked next")
        XCTAssertTrue(ActionCatalog.search("keyboard layout", trigger: nil).contains(.switchLayout))
        XCTAssertNil(ActionCatalog.problem(in: .switchLayout(target: .next)))
        XCTAssertNotNil(ActionCatalog.problem(in: .switchLayout(target: .chosen(id: ""))))
        for key in ModifierTapKey.allCases {
            XCTAssertNotEqual(Trigger.modifierTap(key: key).title, "")
            XCTAssertEqual(Trigger.modifierTap(key: key).sourceModuleID, "keyboard")
        }
    }

    private func warnings(_ draft: Trigger, against other: Trigger, apps: [String]? = nil) -> [RuleWarning] {
        var rule = Rule(name: "draft", trigger: draft, actions: [.hideFrontApp])
        rule.onlyInApps = apps
        var existing = Rule(name: "other", trigger: other, actions: [.hideFrontApp])
        existing.onlyInApps = apps == nil ? nil : ["test.other"]
        return RuleWarnings.check(RuleDraft(rule: rule), against: [existing], systemGestures: []).filter {
            switch $0 {
            case .tapAlsoDoublePressed, .doublePressAlsoTapped: return true
            default: return false
            }
        }
    }

    func testTheEditorSaysThatBothRunWithADoublePressOfTheSameModifier() {
        XCTAssertEqual(warnings(.modifierTap(key: .rightCommand), against: .doublePress("command")).count, 1)
        XCTAssertEqual(warnings(.doublePress("command"), against: .modifierTap(key: .leftCommand)).count, 1)
        XCTAssertEqual(warnings(.modifierTap(key: .rightCommand), against: .doublePress("shift")).count, 0)
        XCTAssertEqual(warnings(.modifierTap(key: .rightCommand), against: .doublePress("command"), apps: ["test.one"]).count, 0, "never in the same app")
    }

    /// #129: a sequence whose time is up (the timer not yet run) holds nothing: the next press alone counts.
    func testThePressAfterAnExpiredSequenceCounts() {
        let sequence = Trigger.keySequence(leader: KeyCombo(key: "keycode:17", modifiers: []), keys: ["keycode:21"]).canonical
        var arbiter = KeyArbiter(sequences: KeyPressSettings(sequenceTimeout: 1).sequenceSet(triggers: [sequence]),
                                 modifierTaps: [watcher()])
        arbiter.canFire = { if case .keyboardShortcut = $0 { return false } else { return true } }
        arbiter.modifierTapMayFire = { _ in true }
        _ = arbiter.handle(.down(17, at: 1))
        _ = arbiter.handle(.up(17, at: 1.05))
        _ = arbiter.handle(down(at: 5))
        _ = arbiter.handle(up(at: 5.1))
        XCTAssertEqual(arbiter.takeTriggers(), [.modifierTap(key: right)])
    }

    /// #129: macOS's own times say it was held too long, although the down reached the thread late.
    func testAPressTooLongByTheEventsOwnTimesDoesNotCount() {
        var watcher = watcher()
        var pressed = down(at: 20.09)
        pressed.eventTime = 20
        var released = up(at: 20.38)
        released.eventTime = 20.38
        _ = watcher.see(pressed, dexterityHolds: false)
        XCTAssertNil(watcher.see(released, dexterityHolds: false), "0.38 s, the limit is 0.3")
    }
}
