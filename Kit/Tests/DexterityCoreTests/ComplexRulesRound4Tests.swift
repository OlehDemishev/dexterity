import XCTest
@testable import DexterityCore

/// Round 4 of #108: apostrophes shown as they are, every look-alike marked, texts that fit their frames, and a rule that cannot be
/// checked is never read.
final class ComplexRulesRound4Tests: XCTestCase {
    private let tap = Trigger.trackpadTap(fingers: 3)

    func testTheThreeApostrophesBetweenLettersAreShownAsTheyAreWithoutANote() {
        for name in ["п’ять", "об'єкт", "l’édition", "pʼq", "don't"] {
            let rule = Rule(name: "R", trigger: tap, actions: [.setVariable(name: name, value: name), .toggleVariable(name: name)],
                            conditions: [RuleCondition(variable: name, value: name)])
            for item in ApprovalDisplay.items(rule) {
                XCTAssertFalse(item.text.contains("⟨U+"), "\(name): \(item.text)")
                XCTAssertTrue(item.text.contains(name), "\(name): \(item.text)")
                XCTAssertFalse(item.hasHiddenCharacters, "\(name): no note about invisible characters")
            }
        }
        // Built in memory (a file refuses them): an apostrophe or quotation mark anywhere else is still shown as a code point.
        for name in ["'a", "a'", "a'’b'", "a“b", "a”b"] {
            let items = ApprovalDisplay.items(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [RuleCondition(variable: name)]))
            XCTAssertTrue(items[0].hasHiddenCharacters, name)
        }
    }

    func testEveryNameWithLookAlikesIsMarkedAndOnlyThose() {
        for name in ["abc \u{0531}\u{0532}", "abc \u{13A0}", "ab\u{A4D0}", "ａbc", "x\u{1D41A}", "p\u{0251}ss", "日本語 abc", "p\u{0430}ss", "\u{03BF}k", "\u{0430}\u{03B1}", "\u{FF41}"] {
            XCTAssertTrue(VariableRules.mixesAlphabets(name), name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        }
        for name in ["日本語", "\u{0531}\u{0532}\u{0533}", "abc", "привіт", "αβγ", "abc 123", "a\u{0301}b", "don't", "x1-2", "ひらがな カタカナ 漢字", "e\u{0301}"] {
            XCTAssertFalse(VariableRules.mixesAlphabets(name), name)
        }
        XCTAssertFalse(VariableRules.isValid("a\u{A78B}b"))
        XCTAssertFalse(VariableRules.isValid("a\u{A78C}b"))
    }

    func testTheLookAlikeWarningTakesTheThreeApostrophesAsOne() {
        let other = Rule(name: "O", trigger: .trackpadTap(fingers: 2), actions: [.toggleVariable(name: "п’ять")])
        let draft = RuleDraft(name: "D", trigger: tap, actions: [DraftAction(action: .hideFrontApp)], conditions: [DraftCondition(condition: RuleCondition(variable: "п'ять"))])
        XCTAssertTrue(RuleWarnings.check(draft, against: [other]).contains(.variableLooksAlike(name: "п'ять", other: "п’ять")))
        let third = Rule(name: "O", trigger: .trackpadTap(fingers: 2), actions: [.toggleVariable(name: "пʼять")])
        XCTAssertTrue(RuleWarnings.check(draft, against: [third]).contains(.variableLooksAlike(name: "п'ять", other: "пʼять")))
        // Fullwidth and plain are one name to the eye as well.
        XCTAssertEqual(VariableRules.skeleton("ａbc"), VariableRules.skeleton("abc"))
    }

    /// #129: capitals of other alphabets look like Latin ones too.
    func testCapitalLookAlikesAreSeen() {
        XCTAssertEqual(VariableRules.skeleton("НОМЕ"), VariableRules.skeleton("HOME"))
        XCTAssertEqual(VariableRules.skeleton("ΖΟΟΜ"), VariableRules.skeleton("zoom"))
        XCTAssertEqual(VariableRules.skeleton("Υ"), VariableRules.skeleton("y"))
    }

    /// Texts of the problems end without a full stop, because the frames add one ("Condition 1: …."), in every language.
    func testTheProblemTextsFitTheirFramesInEveryLanguage() {
        let id = UUID()
        let hostile = ["", " a", "a\u{201D}b", String(repeating: "x", count: 41), "x\u{0301}\u{0302}\u{0303}", "a  b", "a\u{200B}b"]
        for language in ["en", "de", "fr", "uk", "pl", "es", "ru"] {
            Loc.$override.withValue(language) {
                var inner: [String] = []
                for text in hostile {
                    if let message = ActionCatalog.variableProblem(name: text) { inner.append(message) }
                    if let message = ActionCatalog.valueProblem(text) { inner.append(message) }
                }
                inner.append(ActionCatalog.problem(in: .pressKeys(combos: [])) ?? "")
                inner.append(ActionCatalog.problem(in: .pressKeys(combos: (0..<33).map { _ in KeyCombo(key: "a", modifiers: []) })) ?? "")
                inner.append(ActionCatalog.problem(in: .setVariable(name: "", value: "on")) ?? "")
                XCTAssertGreaterThan(inner.count, 10, language)
                for message in inner {
                    XCTAssertFalse(message.isEmpty, language)
                    XCTAssertFalse(message.hasSuffix(".") || message.hasSuffix("。") || message.hasSuffix("…"), "\(language): “\(message)” ends with a stop the frame adds")
                    for frame in [DraftProblem.action(id: id, position: 1, message: message), .condition(id: id, position: 1, message: message)] {
                        XCTAssertFalse(frame.message.contains("..") || frame.message.contains(".。"), "\(language): \(frame.message)")
                    }
                }
            }
        }
    }

    func testARuleThatCannotBeCheckedIsNeverRead() throws {
        func decode(_ rule: String) throws -> RuleFile {
            try JSONDecoder().decode(RuleFile.self, from: Data(#"{"schemaVersion": 1, "profile": "default", "rules": [\#(rule)]}"#.utf8))
        }
        let trigger = #"{"keyboardShortcut": {"combo": {"key": "j", "modifiers": []}}}"#
        // A number no Swift type holds somewhere in the rule: the check for conditions in a wrong place cannot be made.
        for extra in [#""x": 1e999"#, #""x": {"deep": [1, 2, -1e999]}"#] {
            let file = try decode(#"{"name": "R", "trigger": \#(trigger), \#(extra), "actions": [{"hideFrontApp": {}}]}"#)
            XCTAssertEqual(file.rules, [], extra)
            XCTAssertEqual(file.unreadableRules.count, 1, extra)
        }
        // Without such a number, an unknown key is read as before.
        XCTAssertEqual(try decode(#"{"name": "R", "trigger": \#(trigger), "x": 1e5, "actions": [{"hideFrontApp": {}}]}"#).rules.count, 1)
        // A repeated key: whichever Foundation keeps, the check and the reading see the same one, so a rule cannot pass the check on
        // one trigger and run another.
        let conditional = #"{"conditional": {"trigger": \#(trigger), "conditions": [{"variable": "a", "is": "on"}]}}"#
        let first = try decode(#"{"name": "R", "trigger": \#(conditional), "trigger": \#(trigger), "actions": [{"hideFrontApp": {}}]}"#)
        let second = try decode(#"{"name": "R", "trigger": \#(trigger), "trigger": \#(conditional), "actions": [{"hideFrontApp": {}}]}"#)
        // Whichever Foundation keeps of two, what was read is one of them as a whole, and the two orders keep different ones.
        for file in [first, second] {
            XCTAssertEqual(file.rules.count, 1)
            XCTAssertEqual(file.rules.first?.trigger, .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [])))
        }
        XCTAssertEqual(first.rules.flatMap(\.conditions).count + second.rules.flatMap(\.conditions).count, 1)
        // A key that would be refused (conditions beside the trigger) can never pass the check and be the one read.
        let misplaced = #"{"keyboardShortcut": {"combo": {"key": "j", "modifiers": []}}, "conditions": []}"#
        let orders = try [(misplaced, trigger), (trigger, misplaced)].map {
            try decode(#"{"name": "R", "trigger": \#($0.0), "trigger": \#($0.1), "actions": [{"hideFrontApp": {}}]}"#)
        }
        XCTAssertEqual(orders.map(\.rules.count).reduce(0, +), 1, "read in one order, refused in the other")
        XCTAssertEqual(orders.map(\.unreadableRules.count).reduce(0, +), 1)
    }

    /// The lenient leader sequence of #133 (no `modifiers`, no `keys`) is read inside `conditional` as well as outside, and the check for
    /// the word "conditions" holds in both forms.
    func testALeaderWithoutModifiersIsReadInsideConditionalToo() throws {
        func decode(_ rule: String) throws -> RuleFile {
            try JSONDecoder().decode(RuleFile.self, from: Data(#"{"schemaVersion": 1, "profile": "default", "rules": [\#(rule)]}"#.utf8))
        }
        let lenient = #"{"keySequence": {"leader": {"key": "f13"}, "keys": ["l"]}}"#
        let outside = try decode(#"{"name": "R", "trigger": \#(lenient), "actions": [{"hideFrontApp": {}}]}"#)
        XCTAssertEqual(outside.rules.count, 1)
        let inside = try decode(#"{"name": "R", "trigger": {"conditional": {"trigger": \#(lenient), "conditions": [{"variable": "a", "is": "on"}]}}, "actions": [{"hideFrontApp": {}}]}"#)
        XCTAssertEqual(inside.rules.count, 1)
        XCTAssertEqual(inside.rules.first?.trigger, outside.rules.first?.trigger)
        XCTAssertEqual(inside.rules.first?.conditions, [RuleCondition(variable: "a")])
        // A typo stays unreadable in both, and the misplaced word is refused beside either form.
        let typo = #"{"keySequence": {"leader": {"key": "f13", "modifier": []}, "keys": ["l"]}}"#
        XCTAssertEqual(try decode(#"{"name": "R", "trigger": {"conditional": {"trigger": \#(typo), "conditions": [{"variable": "a", "is": "on"}]}}, "actions": [{"hideFrontApp": {}}]}"#).rules, [])
        XCTAssertEqual(try decode(#"{"name": "R", "trigger": \#(lenient), "conditions": [{"variable": "a", "is": "on"}], "actions": [{"hideFrontApp": {}}]}"#).rules, [])
        XCTAssertEqual(try decode(#"{"name": "R", "trigger": {"conditional": {"trigger": \#(lenient), "conditions": [{"variable": "a", "is": "on"}]}}, "conditions": [], "actions": [{"hideFrontApp": {}}]}"#).rules, [])
    }
}
