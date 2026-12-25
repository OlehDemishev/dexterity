import XCTest
@testable import DexterityCore

/// The rows of the Shortcuts window (#113): formatting, conflicts, search and filter.
final class ShortcutSheetTests: XCTestCase {
    private func rule(_ name: String, _ trigger: Trigger, enabled: Bool = true, only: [String]? = nil, except: [String]? = nil,
                      conditions: [RuleCondition] = []) -> Rule {
        Rule(name: name, enabled: enabled, trigger: trigger, onlyInApps: only, exceptApps: except, actions: [.hideFrontApp],
             conditions: conditions)
    }

    private func shortcut(_ key: String, _ modifiers: [KeyModifier]) -> Trigger {
        .keyboardShortcut(combo: KeyCombo(key: key, modifiers: modifiers))
    }

    private let spotlight = SystemShortcut(id: 64, code: 49, modifiers: .cmd)

    private func rows(_ rules: [Rule], _ system: [SystemShortcut] = [], waiting: Set<UUID> = []) -> [ShortcutRow] {
        Loc.$override.withValue("en") { ShortcutSheet.rows(rules: rules, waiting: waiting, system: system) }
    }

    private func row(_ rows: [ShortcutRow], _ name: String) -> ShortcutRow {
        rows.first { $0.name == name } ?? ShortcutRow(id: .system(-1), keys: "", name: "missing", isOn: false, isWaiting: false,
                                                      onlyInApps: [], exceptApps: [], conflicts: [], keyNames: [])
    }

    func testListsEveryKeyboardTriggerAndNothingElse() {
        let waits = rule("Waits", shortcut("w", [.cmd]))
        let all = rows([
            rule("Tap", .trackpadTap(fingers: 4)),
            rule("Combo", shortcut("t", [.cmd, .ctrl, .opt, .shift])),
            rule("Double", .doublePress("command"), enabled: false),
            rule("Chord", .chord("j", "k")),
            rule("Sequence", .keySequence(leader: KeyCombo(key: "f13", modifiers: []), keys: ["l"])),
            rule("Typed", .typed(";pause")),
            waits
        ], waiting: [waits.id])
        XCTAssertEqual(all.map(\.name), ["Combo", "Double", "Chord", "Sequence", "Typed", "Waits"])
        XCTAssertEqual(row(all, "Combo").keys, "⌃⌥⇧⌘T")
        XCTAssertEqual(row(all, "Double").keys, "Double press of the Command key")
        XCTAssertFalse(row(all, "Double").isOn)
        XCTAssertTrue(row(all, "Waits").isWaiting)
        XCTAssertFalse(row(all, "Combo").isWaiting)
        XCTAssertTrue(all.allSatisfy(\.isDexterity))
    }

    /// #129: a rule that waits for approval does not run, so it blocks no other.
    func testAWaitingRuleBlocksNoOtherRow() {
        let waits = rule("Waits", shortcut("space", [.cmd]))
        let all = rows([waits, rule("Runs", shortcut("space", [.cmd]))], [spotlight], waiting: [waits.id])
        XCTAssertFalse(row(all, "Runs").conflicts.contains { $0.contains("Waits") }, "\(row(all, "Runs").conflicts)")
        XCTAssertFalse(all.filter { !$0.isDexterity }.contains { $0.conflicts.contains { $0.contains("Waits") } })
    }

    /// #129: a whole key name finds its key even when it begins a modifier's name.
    func testSearchingCommaFindsTheCommaKey() {
        Loc.$override.withValue("en") {
            let all = rows([rule("One", shortcut("comma", [.ctrl])), rule("Two", shortcut("x", [.cmd])), rule("Three", .typed("alt"))])
            func found(_ query: String) -> [String] { ShortcutSheet.filtered(all, by: .all, query: query, appName: { $0 }).map(\.name) }
            XCTAssertEqual(found("comma"), ["One", "Two"], "the key, and Command as before")
            XCTAssertTrue(found("alt").contains("Three"), "an abbreviation that is a modifier's name")
        }
    }

    /// #129: a hand-written "keycode:49" never runs, so it is not drawn as ⌘Space.
    func testADeadKeyCodeSpellingIsNotDrawnAsItsKey() {
        let all = rows([rule("Dead", shortcut("keycode:49", [.cmd]))])
        XCTAssertNotEqual(row(all, "Dead").keys, "⌘Space")
    }

    /// #129: the key is "Command" where macOS says so, not the word for an order.
    func testTheCommandKeyIsNotTranslatedAsAWord() {
        for language in ["ru", "uk", "pl"] {
            Loc.$override.withValue(language) { XCTAssertEqual(Loc.string("Command", comment: ""), "Command", language) }
        }
    }

    func testFormatsKeys() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(ShortcutSheet.keys(code: 123, modifiers: .ctrl, globe: true), "fn ⌃←")
            XCTAssertEqual(ShortcutSheet.keys(code: 49, modifiers: [.opt, .cmd]), "⌥⌘Space")
            XCTAssertEqual(ShortcutSheet.keys(code: 107, modifiers: []), "F14")
            XCTAssertEqual(ShortcutSheet.keys(code: 50, modifiers: .cmd), "⌘`")
            XCTAssertEqual(ShortcutSheet.keys(code: 42, modifiers: .cmd), "⌘\\")
            XCTAssertEqual(ShortcutSheet.keys(code: 102, modifiers: .cmd), "⌘Key 102")
        }
    }

    func testARuleAndAMacOSShortcutWithTheSameKeys() {
        let all = rows([rule("Mine", shortcut("space", [.cmd]))], [spotlight])
        XCTAssertEqual(row(all, "Mine").conflicts, ["macOS uses the same keys: Show Spotlight search."])
        XCTAssertEqual(row(all, "Show Spotlight search").conflicts, ["The rule “Mine” uses the same keys."])
    }

    func testNoConflictWhenEitherIsOffOrTheKeysDiffer() {
        var off = spotlight
        off.enabled = false
        let mine = rule("Mine", shortcut("space", [.cmd]))
        for system in [off, SystemShortcut(id: 64, code: 49, modifiers: [.cmd, .opt]), SystemShortcut(id: 64, code: 0, modifiers: .cmd)] {
            XCTAssertTrue(rows([mine], [system]).allSatisfy(\.conflicts.isEmpty), "\(system)")
        }
        XCTAssertTrue(rows([rule("Off", shortcut("space", [.cmd]), enabled: false)], [spotlight]).allSatisfy(\.conflicts.isEmpty))
        // Conditions that can never hold together: the rule never runs.
        let never = rule("Never", shortcut("space", [.cmd]),
                         conditions: [RuleCondition(variable: "mode", value: "a"), RuleCondition(variable: "mode", value: "b")])
        XCTAssertTrue(rows([never], [spotlight]).allSatisfy(\.conflicts.isEmpty))
    }

    /// Rules know nothing of fn (`KeyCombo(keyCode:flags:)`): one on ⌃F also runs with fn ⌃F.
    func testARuleAndAMacOSShortcutWithTheGlobeKey() {
        let mine = rule("Mine", shortcut("f", [.ctrl]))
        let all = rows([mine], [SystemShortcut(id: 237, code: 3, modifiers: .ctrl, globe: true)])
        XCTAssertEqual(all.map(\.conflicts), [["macOS uses these keys together with fn: \(ShortcutSheet.title(of: 237))."],
                                              ["The rule “Mine” also runs while fn is held."]])
        // With fn held the arrow is another key.
        XCTAssertTrue(rows([rule("Mine", shortcut("left", [.ctrl]))], [SystemShortcut(id: 240, code: 123, modifiers: .ctrl, globe: true)])
            .allSatisfy(\.conflicts.isEmpty))
    }

    func testTwoRulesWithTheSameTrigger() {
        let keys = shortcut("j", [.cmd])
        let both = rows([rule("A", keys), rule("B", keys)])
        XCTAssertEqual(row(both, "A").conflicts, ["The rule “B” uses the same keys."])
        XCTAssertEqual(row(both, "B").conflicts, ["The rule “A” uses the same keys."])
        let typed = rows([rule("A", .typed(";x")), rule("B", .typed(";x"))])
        XCTAssertEqual(row(typed, "A").conflicts, ["The rule “B” has the same abbreviation."])
    }

    func testRulesThatCannotApplyTogetherDoNotConflict() {
        let keys = shortcut("j", [.cmd])
        func conflicts(_ a: Rule, _ b: Rule) -> Bool { !rows([a, b]).allSatisfy(\.conflicts.isEmpty) }
        XCTAssertFalse(conflicts(rule("A", keys, only: ["a.b"]), rule("B", keys, only: ["c.d"])))
        XCTAssertFalse(conflicts(rule("A", keys, only: ["a.b"]), rule("B", keys, except: ["A.B"])))
        XCTAssertTrue(conflicts(rule("A", keys, only: ["a.b"]), rule("B", keys)))
        XCTAssertFalse(conflicts(rule("A", keys, conditions: [RuleCondition(variable: "mode", value: "on")]),
                                 rule("B", keys, conditions: [RuleCondition(variable: "mode", value: "other")])))
        XCTAssertFalse(conflicts(rule("A", keys), rule("B", keys, enabled: false)))
    }

    func testALeaderSequenceAndItsShortcut() {
        let leader = KeyCombo(key: "w", modifiers: [.ctrl, .opt, .shift, .cmd])
        let all = rows([rule("Seq", .keySequence(leader: leader, keys: ["l"])), rule("Short", .keyboardShortcut(combo: leader))],
                       [SystemShortcut(id: 900, code: 13, modifiers: [.ctrl, .opt, .shift, .cmd])])
        XCTAssertEqual(row(all, "Seq").conflicts, ["macOS uses the same keys: Another macOS shortcut.",
                                                   "The rule “Short” uses the same keys."])
        XCTAssertEqual(row(all, "Short").conflicts, ["macOS uses the same keys: Another macOS shortcut.",
                                                     "The rule “Seq” uses the same keys."])
        XCTAssertEqual(row(all, "Another macOS shortcut").conflicts.count, 2)
    }

    func testHiddenCharactersInANameAreShown() {
        let all = rows([rule("A\u{202E}B", shortcut("space", [.cmd]))], [spotlight])
        XCTAssertFalse(all.contains { $0.name.contains("\u{202E}") || $0.conflicts.joined().contains("\u{202E}") })
    }

    func testSearchAndFilter() {
        let all = rows([rule("Café window", shortcut("left", [.cmd]), only: ["com.example.notes"]),
                        rule("Other", shortcut("space", [.cmd]))], [spotlight])
        func found(_ filter: ShortcutFilter, _ query: String = "") -> [String] {
            Loc.$override.withValue("en") {
                ShortcutSheet.filtered(all, by: filter, query: query, appName: { $0 == "com.example.notes" ? "Notes" : $0 }).map(\.name)
            }
        }
        XCTAssertEqual(found(.all).count, 3)
        XCTAssertEqual(found(.dexterity), ["Café window", "Other"])
        XCTAssertEqual(found(.macOS), ["Show Spotlight search"])
        XCTAssertEqual(found(.conflicts), ["Other", "Show Spotlight search"])
        XCTAssertEqual(found(.all, "cafe"), ["Café window"], "case and accents aside")
        XCTAssertEqual(found(.all, "notes"), ["Café window"], "by app")
        XCTAssertEqual(found(.all, "left"), ["Café window"], "by the key's name")
        XCTAssertEqual(found(.all, "⌘space"), ["Other", "Show Spotlight search"], "by the keys")
        XCTAssertEqual(found(.all, "window ⌘←"), ["Café window"], "every word")
        XCTAssertEqual(found(.macOS, "cafe"), [])
    }
}
