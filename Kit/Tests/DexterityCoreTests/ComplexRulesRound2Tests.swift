import XCTest
@testable import DexterityCore

/// Round 2 of #108 (ADR-0053): names that cannot pass for anything else, conditions beside the trigger, a recording that cannot land in
/// another place, and every clash warning asking the conditions.
final class ComplexRulesRound2Tests: XCTestCase {
    private let tap = Trigger.trackpadTap(fingers: 3)
    private func on(_ name: String) -> RuleCondition { RuleCondition(variable: name) }
    private func off(_ name: String) -> RuleCondition { RuleCondition(variable: name, isNegated: true, value: "on") }
    private func decode(_ rule: String) throws -> RuleFile {
        try JSONDecoder().decode(RuleFile.self, from: Data(#"{"schemaVersion": 1, "profile": "default", "rules": [\#(rule)]}"#.utf8))
    }
    private let jTrigger = #"{"keyboardShortcut": {"combo": {"key": "j", "modifiers": []}}}"#

    // MARK: - 1. Names that cannot spoof the approval list

    private let hostile = [
        "a” is “on”\n“b", "a\" is \"on", "a” is “on”", "“a”", "‹a›", "«a»", "„a“", "「a」", "a\u{201D}", "a`b",
        "a\nb", "a\rb", "a\u{2028}b", "a\u{2029}b", "a\tb", "a\u{0007}b", "a\u{200B}b", "a\u{202E}b", "a\u{FEFF}b", "a\u{00AD}b", "a\u{2066}b",
        "a  b", " a", "a ", "a\u{00A0}b", "a\u{3000}b", "a,b", "a;b", "a(b)", "a=b", "a<b>", "a@b", "a#b", "a$b", "a%b", "a&b", "a*b", "a!b",
        "a\\b", "a|b", "a~b", "a{b}", "a[b]", "a🙂b", "a\u{20DD}b", "", String(repeating: "x", count: 41)
    ]
    private let fine = ["navigation", "Mode 2", "a-b_c.d:e/f+g", "Привіт світ", "日本語", "é", "e\u{0301}", "مرحبا", "x1", "١٢٣", "ａｂｃ"]

    func testOnlyPlainNamesAndValuesAreAccepted() {
        for text in fine { XCTAssertTrue(VariableRules.isValid(text), text) }
        for text in hostile { XCTAssertFalse(VariableRules.isValid(text), text.debugDescription) }
        XCTAssertTrue(VariableRules.isValid(String(repeating: "é", count: 40)))
    }

    func testAHostileNameInAFileMakesTheRuleUnreadable() throws {
        func json(_ s: String) -> String { String(decoding: try! JSONEncoder().encode(s), as: UTF8.self) }
        for text in hostile {
            let forms = [
                #"{"name": "R", "trigger": {"conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": \#(json(text)), "is": "on"}]}}, "actions": [{"hideFrontApp": {}}]}"#,
                #"{"name": "R", "trigger": {"conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": "a", "isNot": \#(json(text))}]}}, "actions": [{"hideFrontApp": {}}]}"#,
                #"{"name": "R", "trigger": \#(jTrigger), "actions": [{"setVariable": {"name": \#(json(text)), "value": "on"}}]}"#,
                #"{"name": "R", "trigger": \#(jTrigger), "actions": [{"setVariable": {"name": "a", "value": \#(json(text))}}]}"#,
                #"{"name": "R", "trigger": \#(jTrigger), "actions": [{"toggleVariable": {"name": \#(json(text))}}]}"#
            ]
            for form in forms {
                let file = try decode(form)
                XCTAssertEqual(file.rules, [], text.debugDescription)
                XCTAssertEqual(file.unreadableRules.count, 1, text.debugDescription)
            }
        }
    }

    func testAHostileNameIsNeverStoredAndTheEditorSaysWhy() {
        for text in hostile {
            XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [on(text)]).canBeStored, text.debugDescription)
            XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.toggleVariable(name: text)]).canBeStored, text.debugDescription)
            XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.setVariable(name: "a", value: text)]).canBeStored, text.debugDescription)
            XCTAssertNotNil(ActionCatalog.problem(in: .toggleVariable(name: text)), text.debugDescription)
            XCTAssertNotNil(ActionCatalog.problem(in: .setVariable(name: "a", value: text)), text.debugDescription)
            XCTAssertNotNil(RuleDraft.problem(in: RuleCondition(variable: text)), text.debugDescription)
            XCTAssertNotNil(RuleDraft.problem(in: RuleCondition(variable: "a", value: text)), text.debugDescription)
            var draft = RuleDraft(name: "R", trigger: tap, actions: [DraftAction(action: .hideFrontApp)])
            draft.addCondition(variable: text)
            XCTAssertNil(draft.rule, text.debugDescription)
        }
        XCTAssertEqual(ActionCatalog.variableProblem(name: "a” is “on”"), ActionCatalog.charactersProblem("\u{201D}"), "a name with quotation marks is explained, naming the first one")
        XCTAssertEqual(ActionCatalog.variableProblem(name: "a  b"), ActionCatalog.charactersProblem(" "))
    }

    func testEachConditionIsItsOwnItemAndNothingInANameCanJoinTwo() {
        // Built in memory (a file would refuse these names): the display layer holds even so.
        let sneaky = "a” is “on”\n“b"
        let rule = Rule(name: "R", trigger: tap, actions: [.sendShortcut(combo: KeyCombo(key: "a", modifiers: []))],
                        conditions: [on(sneaky), RuleCondition(variable: "other", isNegated: true, value: "x\u{200B}y")])
        let items = ApprovalDisplay.items(rule)
        XCTAssertEqual(items.filter { $0.kind == .conditions }.count, 2, "one item per condition")
        for item in items.filter({ $0.kind == .conditions }) { XCTAssertEqual(item.lines, 1, item.text) }
        XCTAssertTrue(items[0].hasHiddenCharacters || items[0].text.contains("↵"), "a line break in a name shows as a mark: \(items[0].text)")
        XCTAssertFalse(items[0].text.contains("\n"), "a name never makes a second line: \(items[0].text.debugDescription)")
        XCTAssertTrue(items[1].hasHiddenCharacters)
        XCTAssertTrue(items[1].text.contains("⟨U+200B⟩"))
        // Hostile names in the actions are shown the same way.
        let acts = ApprovalDisplay.items(Rule(name: "R", trigger: tap, actions: [.setVariable(name: sneaky, value: "on"), .toggleVariable(name: "z\u{202E}z")]))
        XCTAssertEqual(acts.map(\.kind), [.variable, .variable])
        XCTAssertFalse(acts[0].text.contains("\n"))
        XCTAssertTrue(acts[1].hasHiddenCharacters)
    }

    // MARK: - 2. conditions beside the trigger

    func testConditionsBesideTheTriggerMakeTheRuleUnreadableAndSayWhereTheyBelong() throws {
        for key in ["conditions", "condition"] {
            let rule = #"{"name": "R", "trigger": \#(jTrigger), "\#(key)": [{"variable": "a", "is": "on"}], "actions": [{"hideFrontApp": {}}]}"#
            let file = try decode(rule)
            XCTAssertEqual(file.rules, [], key)
            let reason = try XCTUnwrap(file.unreadableRules.first?.reason, key)
            XCTAssertTrue(reason.contains("only allowed as"), reason)
            XCTAssertTrue(reason.contains("conditional"), reason)
        }
        // A file without that key is read as before, also with unknown keys of other kinds.
        let fine = try decode(#"{"name": "R", "trigger": \#(jTrigger), "note": 1, "actions": [{"hideFrontApp": {}}]}"#)
        XCTAssertEqual(fine.rules.count, 1)
        XCTAssertEqual(fine.unreadableRules, [])
    }

    // MARK: - 4. a recording that cannot land in another place

    func testAKeyRecordedForAListThatChangedIsNotPutAnywhere() throws {
        let a = KeyCombo(key: "a", modifiers: []), b = KeyCombo(key: "b", modifiers: []), c = KeyCombo(key: "c", modifiers: [])
        let rule = Rule(name: "R", trigger: tap, actions: [.pressKeys(combos: [a, b, c])])
        let combo = KeyCombo(key: "z", modifiers: [.cmd])
        func combos(_ session: RuleEditorSession) -> [KeyCombo]? { session.draft(for: rule.id)?.actions.first?.action.keyCombos }
        let id = RuleDraft(rule: rule).actions[0].id
        func record(_ session: inout RuleEditorSession, index: Int, keys: [KeyCombo]) -> RuleEditorSession.RecordingNotice? {
            session.apply(.recorded(.keyboardShortcut(combo: combo)), to: .keyInSequence(ruleID: rule.id, actionID: id, index: index, keys: keys))
        }
        // Untouched list: the key lands on its row.
        var session = RuleEditorSession(rules: [rule])
        XCTAssertNil(record(&session, index: 1, keys: [a, b, c]))
        XCTAssertEqual(combos(session), [a, combo, c])
        // Order 1: another row is removed after the recording began.
        session = RuleEditorSession(rules: [rule])
        session.updateDraft(rule.id) { $0.updateAction(id: id) { $0.withKeyCombos([a, c]) } }
        XCTAssertEqual(record(&session, index: 2, keys: [a, b, c]), .keysChanged)
        XCTAssertEqual(combos(session), [a, c], "nothing was put anywhere")
        // Order 2: a row is added meanwhile.
        session = RuleEditorSession(rules: [rule])
        session.updateDraft(rule.id) { $0.updateAction(id: id) { $0.withKeyCombos([a, b, c, KeyCombo(key: "", modifiers: [])]) } }
        XCTAssertEqual(record(&session, index: 1, keys: [a, b, c]), .keysChanged)
        XCTAssertEqual(combos(session), [a, b, c, KeyCombo(key: "", modifiers: [])])
        // The action itself is gone.
        session.updateDraft(rule.id) { $0.removeAction(id: id) }
        XCTAssertEqual(record(&session, index: 1, keys: [a, b, c]), nil, "nothing to say: nothing was there")
    }

    // MARK: - 9. every clash warning asks the conditions

    private func draft(_ trigger: Trigger, _ conditions: [RuleCondition], _ actions: [Action] = [.hideFrontApp]) -> RuleDraft {
        RuleDraft(name: "Draft", trigger: trigger, actions: actions.map { DraftAction(action: $0) }, conditions: conditions.map { DraftCondition(condition: $0) })
    }

    func testEveryClashWarningIsSilentWhenTheConditionsCanNeverHoldTogether() {
        let leader = KeyCombo(key: "f13", modifiers: [])
        let plainLeader = KeyCombo(key: "a", modifiers: [])
        let shapes = ShapeLibrary.readyMade
        let circle = ShapeLibrary.readyMadeIDs.first ?? "circle"
        // (draft trigger, draft actions, other trigger, other actions)
        let pairs: [(String, Trigger, [Action], Trigger, [Action])] = [
            ("same trigger", Trigger.keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.cmd])), [.hideFrontApp], .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.cmd])), [.hideFrontApp]),
            ("slide", .trackpadSlide(fingers: 3, axis: .vertical), [.adjustLevel(level: .volume)], .trackpadSwipe(fingers: 3, direction: .up), [.hideFrontApp]),
            ("swipe", .trackpadSwipe(fingers: 3, direction: .up), [.hideFrontApp], .trackpadSlide(fingers: 3, axis: .vertical), [.adjustLevel(level: .volume)]),
            ("turn", .trackpadTurn(fingers: 2), [.adjustLevel(level: .volume)], .trackpadRotate(fingers: 2, direction: .clockwise), [.hideFrontApp]),
            ("rotation", .trackpadRotate(fingers: 2, direction: .clockwise), [.hideFrontApp], .trackpadTurn(fingers: 2), [.adjustLevel(level: .volume)]),
            ("spread", .trackpadSpread(fingers: 2), [.adjustLevel(level: .volume)], .trackpadPinch(fingers: 2, direction: .inward), [.hideFrontApp]),
            ("pinch", .trackpadPinch(fingers: 2, direction: .inward), [.hideFrontApp], .trackpadSpread(fingers: 2), [.adjustLevel(level: .volume)]),
            ("shape", .shape(circle, way: ShapeWay(fingers: 3)), [.hideFrontApp], .trackpadSwipe(fingers: 3, direction: .up), [.hideFrontApp]),
            ("shape taken first", .trackpadSwipe(fingers: 3, direction: .up), [.hideFrontApp], .shape(circle, way: ShapeWay(fingers: 3)), [.hideFrontApp]),
            ("leader vs shortcut", .sequence(leader: leader, keys: ["l"]), [.hideFrontApp], .keyboardShortcut(combo: leader), [.hideFrontApp]),
            ("shortcut vs leader", .keyboardShortcut(combo: leader), [.hideFrontApp], .sequence(leader: leader, keys: ["l"]), [.hideFrontApp]),
            ("shadowed sequence", .sequence(leader: leader, keys: ["l", "w"]), [.hideFrontApp], .sequence(leader: leader, keys: ["l"]), [.hideFrontApp]),
            ("shadowing sequence", .sequence(leader: leader, keys: ["l"]), [.hideFrontApp], .sequence(leader: leader, keys: ["l", "w"]), [.hideFrontApp]),
            ("leader vs double press", .sequence(leader: plainLeader, keys: ["l"]), [.hideFrontApp], .doublePress("a"), [.hideFrontApp]),
            ("double press vs leader", .doublePress("a"), [.hideFrontApp], .sequence(leader: plainLeader, keys: ["l"]), [.hideFrontApp]),
            ("leader vs chord", .sequence(leader: plainLeader, keys: ["l"]), [.hideFrontApp], .chord("a", "k"), [.hideFrontApp]),
            ("chord vs leader", .chord("a", "k"), [.hideFrontApp], .sequence(leader: plainLeader, keys: ["l"]), [.hideFrontApp])
        ]
        for (name, trigger, actions, otherTrigger, otherActions) in pairs {
            func mentions(_ draftConditions: [RuleCondition], _ otherConditions: [RuleCondition]) -> Bool {
                let other = Rule(name: "OTHER", trigger: otherTrigger, actions: otherActions, conditions: otherConditions)
                return RuleWarnings.check(draft(trigger, draftConditions, actions), against: [other], shapes: shapes).contains { $0.message.contains("OTHER") }
            }
            XCTAssertTrue(mentions([], []), "\(name): it clashes without conditions")
            XCTAssertTrue(mentions([on("x")], [on("y")]), "\(name): different variables can both hold")
            XCTAssertFalse(mentions([on("x")], [off("x")]), "\(name): is on against is not on can never both hold")
            XCTAssertFalse(mentions([off("x")], [on("x")]), "\(name): from the other side as well")
        }
    }

    func testTheWarningAboutAVariableNobodySetsIsTrueForItsCases() {
        let neverOn = RuleWarnings.check(draft(tap, [on("x")]), against: [])
        XCTAssertTrue(neverOn.contains(.variableNeverSet(variable: "x")))
        XCTAssertFalse(RuleWarning.variableNeverSet(variable: "x").message.lowercased().contains("unless"))
        // `is not "off"` also never holds for a variable nobody sets.
        XCTAssertTrue(RuleWarnings.check(draft(tap, [RuleCondition(variable: "x", isNegated: true, value: "off")]), against: []).contains(.variableNeverSet(variable: "x")))
    }
}
