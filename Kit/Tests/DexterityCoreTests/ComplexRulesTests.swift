import XCTest
@testable import DexterityCore

/// Complex rules (#108, ADR-0053): the file format, the order of rules, the context every lookup takes, fingerprints, what an
/// approval shows, the editor's draft, sentence and warnings.
final class ComplexRulesTests: XCTestCase {
    private let tap = Trigger.trackpadTap(fingers: 3)
    private func shortcut(_ key: String, _ modifiers: [KeyModifier] = []) -> Trigger {
        .keyboardShortcut(combo: KeyCombo(key: key, modifiers: modifiers))
    }
    private func on(_ name: String) -> RuleCondition { RuleCondition(variable: name) }
    private func off(_ name: String) -> RuleCondition { RuleCondition(variable: name, isNegated: true, value: "on") }
    private func file(_ rules: [String]) -> String {
        #"{"schemaVersion": 1, "profile": "default", "rules": [\#(rules.joined(separator: ", "))]}"#
    }
    private func decode(_ text: String) throws -> RuleFile {
        try JSONDecoder().decode(RuleFile.self, from: Data(text.utf8))
    }
    private func raw(_ text: String) throws -> RawJSON { try JSONDecoder().decode(RawJSON.self, from: Data(text.utf8)) }
    private let jTrigger = #"{"keyboardShortcut": {"combo": {"key": "j", "modifiers": []}}}"#

    // MARK: - File format (ADR-0053 point 6)

    func testAConditionalRuleIsWrittenInsideItsTriggerAndReadBack() throws {
        let rule = Rule(name: "Down", trigger: shortcut("j"), actions: [.sendShortcut(combo: KeyCombo(key: "down", modifiers: []))],
                        conditions: [on("navigation"), off("insert")])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = String(decoding: try encoder.encode(rule), as: UTF8.self)
        XCTAssertTrue(text.contains(#""trigger":{"conditional":{"conditions":[{"is":"on","variable":"navigation"},{"isNot":"on","variable":"insert"}],"trigger":{"keyboardShortcut""#), text)
        XCTAssertFalse(text.contains(#""conditions":[{"is":"on","variable":"navigation"},{"isNot":"on","variable":"insert"}],"enabled""#), "never beside the trigger, where an older version would not see it")
        let back = try JSONDecoder().decode(Rule.self, from: Data(text.utf8))
        XCTAssertEqual(back, rule)
        XCTAssertEqual(back.trigger, shortcut("j"), "the rule's trigger is the plain trigger in memory")
    }

    func testAnOlderVersionCannotReadTheTriggerOfAConditionalRule() throws {
        // What beta.237 does with it is shown by the decoder of that tag, extracted with `git archive`: its `Trigger` knows no
        // `conditional` key, so the rule is unreadable there and is kept (ADR-0030). Here: the same decoder step, `Trigger` alone.
        let conditional = #"{"conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": "a", "is": "on"}]}}"#
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(conditional.utf8)))
        // Written with `conditions` beside the trigger, an older version would run the rule without them: never written that way.
        let rule = Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [on("a")])
        let json = try raw(String(decoding: JSONEncoder().encode(rule), as: UTF8.self))
        guard case .object(let object) = json else { return XCTFail() }
        XCTAssertNil(object["conditions"])
        guard case .object(let trigger)? = object["trigger"] else { return XCTFail() }
        XCTAssertEqual(Set(trigger.keys), ["conditional"])
    }

    func testAnUnknownOrBrokenConditionMakesTheRuleUnreadableNeverUnconditional() throws {
        func conditional(_ conditions: String, extra: String = "") -> String {
            #"{"name": "R", "trigger": {"conditional": {"trigger": \#(jTrigger), "conditions": \#(conditions)\#(extra)}}, "actions": [{"hideFrontApp": {}}]}"#
        }
        let bad = [
            conditional(#"[{"variable": "a", "isOver": "on"}]"#),
            conditional(#"[{"variable": "a", "is": "on", "also": 1}]"#),
            conditional(#"[{"variable": "a", "is": "on", "isNot": "off"}]"#),
            conditional(#"[{"variable": "a"}]"#),
            conditional(#"[{"is": "on"}]"#),
            conditional(#"[{"variable": "", "is": "on"}]"#),
            conditional(#"[{"variable": "a", "is": ""}]"#),
            conditional(#"[{"variable": "\#(String(repeating: "x", count: 41))", "is": "on"}]"#),
            conditional(#"[{"variable": "a", "is": "\#(String(repeating: "x", count: 41))"}]"#),
            conditional(#"[{"variable": "a", "is": 1}]"#),
            conditional(#"[{"variable": "a", "is": "on"}, {"time": 5}]"#),
            conditional("[]"),
            conditional(#"[{"variable": "a", "is": "on"}]"#, extra: #", "more": 1"#),
            conditional(#""a is on""#),
            // Nested: the inner trigger is never `conditional` again.
            #"{"name": "N", "trigger": {"conditional": {"trigger": {"conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": "a", "is": "on"}]}}, "conditions": [{"variable": "b", "is": "on"}]}}, "actions": [{"hideFrontApp": {}}]}"#,
            // `conditional` beside another trigger key.
            #"{"name": "B", "trigger": {"trackpadTap": {"fingers": 3}, "conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": "a", "is": "on"}]}}, "actions": [{"hideFrontApp": {}}]}"#
        ]
        for text in bad {
            let decoded = try decode(file([text]))
            XCTAssertEqual(decoded.rules, [], "never read as a rule without its conditions: \(text)")
            XCTAssertEqual(decoded.unreadableRules.count, 1, text)
            // Saved back as it was.
            let saved = try JSONEncoder().encode(decoded)
            let before = try raw(file([text])), after = try JSONDecoder().decode(RawJSON.self, from: saved)
            guard case .object(let a) = before, case .object(let b) = after, case .array(let x)? = a["rules"], case .array(let y)? = b["rules"] else { return XCTFail() }
            XCTAssertEqual(x, y, "kept unchanged: \(text)")
        }
    }

    func testTheUserIsToldWhereAnUnreadableConditionIs() throws {
        let text = #"{"name": "R", "trigger": {"conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": "a", "is": "on"}, {"variable": "b", "isOver": "on"}]}}, "actions": [{"hideFrontApp": {}}]}"#
        let decoded = try decode(file([text]))
        XCTAssertEqual(decoded.unreadableRules.first?.summary, "Rule 1 “R”: trigger.conditional.conditions[1]: unknown or invalid value")
        XCTAssertFalse(decoded.unreadableRules.first?.summary.contains("isOver") ?? true, "never a value from the file (ADR-0015)")
    }

    func testARuleTheFileCouldNotReadBackIsNotStorable() {
        XCTAssertTrue(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [on("a")]).canBeStored)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [on("")]).canBeStored)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [RuleCondition(variable: "a", value: String(repeating: "v", count: 41))]).canBeStored)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.pressKeys(combos: [])]).canBeStored)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.pressKeys(combos: (0..<33).map { _ in KeyCombo(key: "a", modifiers: []) })]).canBeStored)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.setVariable(name: "a", value: "")]).canBeStored)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.toggleVariable(name: String(repeating: "n", count: 41))]).canBeStored)
        // What the editor lets through is always storable.
        var draft = RuleDraft(name: "R", trigger: tap, actions: [DraftAction(action: .setVariable(name: "mode", value: "on"))])
        draft.addCondition(variable: "nav")
        XCTAssertTrue(draft.rule?.canBeStored ?? false)
    }

    func testAGoodConditionalRuleWithEveryOptionIsRead() throws {
        let text = #"{"name": "R", "trigger": {"conditional": {"trigger": \#(jTrigger), "conditions": [{"variable": "a b", "is": "on"}, {"variable": "c", "isNot": "x y"}]}}, "onlyInApps": ["com.apple.Safari"], "actions": [{"hideFrontApp": {}}]}"#
        let decoded = try decode(file([text]))
        XCTAssertEqual(decoded.unreadableRules, [])
        XCTAssertEqual(decoded.rules.first?.conditions, [RuleCondition(variable: "a b"), RuleCondition(variable: "c", isNegated: true, value: "x y")])
        let forty = String(repeating: "é", count: 40)
        XCTAssertNotNil(try? JSONDecoder().decode(RuleCondition.self, from: Data(#"{"variable": "\#(forty)", "is": "\#(forty)"}"#.utf8)), "40 characters are fine")
    }

    func testPressKeysHoldsOneToThirtyTwoKeysInOrderAndNeverCutsAFile() throws {
        func combos(_ count: Int) -> String {
            (0..<count).map { #"{"key": "k\#($0)", "modifiers": []}"# }.joined(separator: ",")
        }
        func rule(_ count: Int) -> String {
            #"{"name": "P", "trigger": \#(jTrigger), "actions": [{"pressKeys": {"combos": [\#(combos(count))]}}]}"#
        }
        let ok = try decode(file([rule(1), rule(32)]))
        XCTAssertEqual(ok.rules.count, 2)
        XCTAssertEqual(ok.rules[1].actions.first?.keyCombos?.map(\.key), (0..<32).map { "k\($0)" }, "in order")
        for count in [0, 33, 100] {
            let bad = try decode(file([rule(count)]))
            XCTAssertEqual(bad.rules, [], "\(count) keys: unreadable, not cut to 32")
            XCTAssertEqual(bad.unreadableRules.count, 1)
        }
        // A key that is not a list at all, or a variable name over 40 characters.
        let broken = [
            #"{"name": "P", "trigger": \#(jTrigger), "actions": [{"pressKeys": {}}]}"#,
            #"{"name": "P", "trigger": \#(jTrigger), "actions": [{"setVariable": {"name": "", "value": "on"}}]}"#,
            #"{"name": "P", "trigger": \#(jTrigger), "actions": [{"setVariable": {"name": "a", "value": "\#(String(repeating: "v", count: 41))"}}]}"#,
            #"{"name": "P", "trigger": \#(jTrigger), "actions": [{"toggleVariable": {"name": "\#(String(repeating: "n", count: 41))"}}]}"#,
            #"{"name": "P", "trigger": \#(jTrigger), "actions": [{"toggleVariable": {}}]}"#
        ]
        XCTAssertEqual(try decode(file(broken)).unreadableRules.count, broken.count)
    }

    func testVariableActionsRoundTrip() throws {
        let rule = Rule(name: "R", trigger: tap, actions: [.setVariable(name: "mode", value: "insert"), .toggleVariable(name: "nav"),
                                                              .pressKeys(combos: [KeyCombo(key: "a", modifiers: [.cmd]), KeyCombo(key: "b", modifiers: [])])])
        let back = try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(back, rule)
    }

    // MARK: - Values and the store

    func testValuesToggleSetAndClear() {
        var values = VariableValues()
        XCTAssertEqual(values.value(of: "a"), "off")
        values.toggle("a")
        XCTAssertEqual(values.value(of: "a"), "on")
        values.toggle("a")
        XCTAssertEqual(values.value(of: "a"), "off")
        XCTAssertTrue(values.isEmpty, "off is not stored")
        values.set("a", to: "insert")
        values.set("b", to: "on")
        XCTAssertEqual(values.toggleResult("a"), "off", "any other value goes off")
        XCTAssertEqual(values.active.map(\.name), ["b"])
        XCTAssertTrue(values.clear())
        XCTAssertFalse(values.clear())
    }

    func testTheStoreLosesNoToggleWhenTwoThreadsWrite() {
        let store = VariableStore()
        let count = 20_000
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            for _ in 0..<count { store.apply([.toggleVariable(name: "x")]) }
        }
        XCTAssertEqual(store.snapshot().value(of: "x"), "off", "an even number of toggles, none lost")
        DispatchQueue.concurrentPerform(iterations: 3) { _ in
            for _ in 0..<(count + 1) { store.apply([.toggleVariable(name: "y")]) }
        }
        XCTAssertEqual(store.snapshot().value(of: "y"), "on", "an odd number of toggles")
        // Several actions of one rule are applied together: nobody sees the middle.
        let together = VariableStore()
        let seen = Atomic2()
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            if index == 0 {
                for _ in 0..<count { together.apply([.setVariable(name: "p", value: "on"), .setVariable(name: "q", value: "on"),
                                                       .setVariable(name: "p", value: "off"), .setVariable(name: "q", value: "off")]) }
                seen.finish()
            } else {
                while !seen.done {
                    let snapshot = together.snapshot()
                    if snapshot.value(of: "p") != snapshot.value(of: "q") { seen.flag() }
                }
            }
        }
        XCTAssertFalse(seen.torn, "a snapshot never shows half of a rule's actions")
    }

    func testKeepOnlyForgetsVariablesNoRuleMentionsAny() {
        var values = VariableValues(["a": "on", "b": "x", "c": "on"])
        XCTAssertTrue(values.keep(only: ["a", "c"]))
        XCTAssertEqual(values.active.map(\.name), ["a", "c"])
        XCTAssertFalse(values.keep(only: ["a", "c", "d"]))
        let rules = [Rule(name: "x", trigger: tap, actions: [.toggleVariable(name: "t")], conditions: [on("u")]),
                     Rule(name: "y", enabled: false, trigger: tap, actions: [.setVariable(name: "s", value: "on")])]
        XCTAssertEqual(VariableNames.mentioned(in: rules), ["t", "u", "s"], "an off rule still mentions its names: it may come back")
    }

    // MARK: - Which rule exists (ADR-0053 points 4 and 5)

    func testARuleWhoseConditionsDoNotHoldDoesNotExist() {
        let rule = Rule(name: "while", trigger: shortcut("j"), actions: [.hideFrontApp], conditions: [on("nav")])
        let index = RuleIndex(rules: [rule], excludedApps: [])
        XCTAssertNil(index.match(shortcut("j"), in: .front("app")))
        XCTAssertEqual(index.unmatched(shortcut("j"), in: .front("app")), .conditionsNotMet)
        var values = VariableValues()
        values.set("nav", to: "on")
        let context = RuleContext(frontBundleID: "app", variables: values)
        XCTAssertEqual(index.match(shortcut("j"), in: context)?.name, "while")
        values.set("nav", to: "insert")
        XCTAssertNil(index.match(shortcut("j"), in: RuleContext(frontBundleID: "app", variables: values)), "another value is not on")
    }

    func testTheNextZoneOrRuleIsTriedWhenConditionsFail() {
        let corner = Rule(name: "corner", trigger: .trackpadTap(fingers: 4, zone: .topLeftCorner), actions: [.hideFrontApp], conditions: [on("a")])
        let whole = Rule(name: "whole", trigger: .trackpadTap(fingers: 4), actions: [.hideFrontApp])
        let index = RuleIndex(rules: [corner, whole], excludedApps: [])
        let tapInCorner = Trigger.trackpadTap(fingers: 4, zone: .topLeftCorner)
        XCTAssertEqual(index.match(tapInCorner, in: .front(nil))?.name, "whole")
        XCTAssertEqual(index.match(tapInCorner, in: RuleContext(frontBundleID: nil, variables: VariableValues(["a": "on"])))?.name, "corner")
        // Two rules for one trigger: the one whose conditions fail is skipped, the other runs.
        let first = Rule(name: "first", trigger: shortcut("k"), actions: [.hideFrontApp], conditions: [on("a")])
        let second = Rule(name: "second", trigger: shortcut("k"), actions: [.quitFrontApp])
        XCTAssertEqual(RuleIndex(rules: [first, second], excludedApps: []).match(shortcut("k"), in: .front(nil))?.name, "second")
    }

    func testOutcomeSaysOnlyInOtherAppsWhenTheAppAloneIsWrong() {
        let rule = Rule(name: "safari", trigger: shortcut("j"), onlyInApps: ["com.apple.Safari"], actions: [.hideFrontApp], conditions: [on("nav")])
        let index = RuleIndex(rules: [rule], excludedApps: ["com.game"])
        XCTAssertEqual(index.unmatched(shortcut("j"), in: .front("com.apple.Mail")), .onlyInOtherApps)
        XCTAssertEqual(index.unmatched(shortcut("j"), in: .front("com.apple.Safari")), .conditionsNotMet)
        XCTAssertEqual(index.unmatched(shortcut("j"), in: .front("com.game")), .appExcluded)
        XCTAssertEqual(index.unmatched(shortcut("z"), in: .front("com.apple.Safari")), .noRule)
    }

    /// The order ADR-0053 point 5 states, held against a brute-force oracle written from the sentence, not from the code.
    func testPrecedenceAgainstABruteForceOracle() {
        var random = SeededRandom(seed: 108)
        let apps = ["a", "b"]
        let names = ["x", "y"]
        for round in 0..<3000 {
            var rules: [Rule] = []
            for number in 0..<Int.random(in: 1...7, using: &random) {
                var conditions: [RuleCondition] = []
                for _ in 0..<Int.random(in: 0...2, using: &random) {
                    conditions.append(RuleCondition(variable: names.randomElement(using: &random)!, isNegated: Bool.random(using: &random),
                                                    value: ["on", "mid"].randomElement(using: &random)!))
                }
                let only: [String]? = Bool.random(using: &random) ? [apps.randomElement(using: &random)!] : nil
                rules.append(Rule(name: "r\(number)", trigger: tap, onlyInApps: only, actions: [.hideFrontApp], conditions: conditions))
            }
            var values = VariableValues()
            for name in names { values.set(name, to: ["off", "on", "mid"].randomElement(using: &random)!) }
            let front: String? = (apps + ["c", nil]).randomElement(using: &random)!
            // The oracle: among the rules that apply (the front app is one of theirs, if they name any; every condition holds),
            // those for particular apps first, then those with conditions, then the file's order.
            func applies(_ rule: Rule) -> Bool {
                if let only = rule.onlyInApps, !only.isEmpty, !(front.map(only.contains) ?? false) { return false }
                return rule.conditions.allSatisfy { condition in
                    let equal = values.value(of: condition.variable) == condition.value
                    return condition.isNegated ? !equal : equal
                }
            }
            let candidates = rules.enumerated().filter { applies($0.element) }
            let best = candidates.min { lhs, rhs in
                func key(_ pair: (offset: Int, element: Rule)) -> [Int] {
                    [pair.element.onlyInApps?.isEmpty == false ? 0 : 1, pair.element.conditions.isEmpty ? 1 : 0, pair.offset]
                }
                return key(lhs).lexicographicallyPrecedes(key(rhs))
            }
            let found = RuleIndex(rules: rules, excludedApps: []).match(tap, in: RuleContext(frontBundleID: front, variables: values))
            var description = "round \(round): front=\(String(describing: front)) values=\(values.active)"
            for rule in rules { description += " [\(rule.name) apps=\(rule.onlyInApps ?? []) if=\(rule.conditions)]" }
            XCTAssertEqual(found?.name, best?.element.name, description)
        }
    }

    func testConditionsCompatibility() {
        XCTAssertTrue(ConditionCompatibility.canHoldTogether([], []))
        XCTAssertFalse(ConditionCompatibility.canHoldTogether([on("a")], [RuleCondition(variable: "a", value: "off")]))
        XCTAssertFalse(ConditionCompatibility.canHoldTogether([on("a")], [off("a")]))
        XCTAssertTrue(ConditionCompatibility.canHoldTogether([off("a")], [off("a")]))
        XCTAssertTrue(ConditionCompatibility.canHoldTogether([on("a")], [RuleCondition(variable: "a", isNegated: true, value: "off")]))
        XCTAssertTrue(ConditionCompatibility.canHoldTogether([on("a")], [on("b")]))
        XCTAssertFalse(ConditionCompatibility.possible([on("a"), RuleCondition(variable: "a", value: "x")]))
    }

    // MARK: - Fingerprints (ADR-0053 point 7)

    func testConditionsEnterTheFingerprintOnlyWhenThereAreAny() {
        let plain = Rule(name: "R", trigger: shortcut("j"), actions: [.sendShortcut(combo: KeyCombo(key: "down", modifiers: []))])
        var conditional = plain
        conditional.conditions = [on("nav")]
        XCTAssertNotEqual(plain.fingerprint, conditional.fingerprint)
        // The same rule with an empty list is the same bytes.
        var empty = plain
        empty.conditions = []
        XCTAssertEqual(plain.fingerprint, empty.fingerprint)
        // Is, is not, the variable and the value each count.
        var other = conditional
        other.conditions = [off("nav")]
        XCTAssertNotEqual(conditional.fingerprint, other.fingerprint)
        other.conditions = [on("nav2")]
        XCTAssertNotEqual(conditional.fingerprint, other.fingerprint)
        other.conditions = [RuleCondition(variable: "nav", value: "onn")]
        XCTAssertNotEqual(conditional.fingerprint, other.fingerprint)
    }

    func testTheOrderOfConditionsAndRepeatsChangeNothing() {
        let a = Rule(name: "R", trigger: tap, actions: [.sendShortcut(combo: KeyCombo(key: "a", modifiers: []))], conditions: [on("x"), off("y")])
        var b = a
        b.conditions = [off("y"), on("x"), on("x")]
        XCTAssertEqual(a.fingerprint, b.fingerprint)
    }

    func testConditionAtomsCannotBeShiftedAcrossTheirBoundaries() {
        func print(_ conditions: [RuleCondition]) -> RuleFingerprint {
            Rule(name: "R", trigger: tap, actions: [.sendShortcut(combo: KeyCombo(key: "a", modifiers: []))], conditions: conditions).fingerprint
        }
        // “a” is “bc” against “ab” is “c”, and one condition against two.
        XCTAssertNotEqual(print([RuleCondition(variable: "a", value: "bc")]), print([RuleCondition(variable: "ab", value: "c")]))
        XCTAssertNotEqual(print([RuleCondition(variable: "a", value: "b"), RuleCondition(variable: "c", value: "d")]),
                          print([RuleCondition(variable: "a", value: "b\u{3}c"), RuleCondition(variable: "d", value: "d")]))
        XCTAssertNotEqual(print([RuleCondition(variable: "a:b", value: "c")]), print([RuleCondition(variable: "a", value: "b:c")]))
    }

    func testNewActionsHaveTheirOwnFingerprints() {
        func print(_ action: Action) -> RuleFingerprint { Rule(name: "R", trigger: tap, actions: [action]).fingerprint }
        let a = KeyCombo(key: "a", modifiers: []), b = KeyCombo(key: "b", modifiers: [])
        XCTAssertNotEqual(print(.pressKeys(combos: [a, b])), print(.pressKeys(combos: [b, a])), "the order is what is typed")
        XCTAssertNotEqual(print(.pressKeys(combos: [a])), print(.sendShortcut(combo: a)))
        XCTAssertNotEqual(print(.setVariable(name: "x", value: "on")), print(.setVariable(name: "x", value: "off")))
        XCTAssertNotEqual(print(.setVariable(name: "x", value: "on")), print(.toggleVariable(name: "x")))
    }

    func testWhatNeedsAnApproval() {
        XCTAssertTrue(Rule(name: "R", trigger: tap, actions: [.pressKeys(combos: [KeyCombo(key: "a", modifiers: [])])]).needsApproval)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.setVariable(name: "x", value: "on"), .toggleVariable(name: "y")]).needsApproval)
        XCTAssertFalse(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [on("x")]).needsApproval, "a condition only limits")
    }

    // MARK: - What an approval shows (ADR-0053 point 7)

    func testTheApprovalShowsConditionsAndNewActionsInFullThroughVisibleText() {
        let hostile = "mode\u{202E}evil\u{200B}"
        let rule = Rule(name: "R", trigger: shortcut("j"), actions: [
            .setVariable(name: hostile, value: "on\u{0007}"),
            .pressKeys(combos: [KeyCombo(key: "a", modifiers: [.cmd]), KeyCombo(key: "q", modifiers: [.cmd, .shift])])
        ], conditions: [RuleCondition(variable: hostile, isNegated: false, value: "x\u{FEFF}y")])
        let items = ApprovalDisplay.items(rule)
        XCTAssertEqual(items.map(\.kind), [.conditions, .variable, .keys])
        for item in items.prefix(2) {
            XCTAssertTrue(item.hasHiddenCharacters, "a hidden character is marked: \(item.kind)")
            XCTAssertFalse(item.text.unicodeScalars.contains("\u{202E}"))
            XCTAssertFalse(item.text.unicodeScalars.contains("\u{200B}"))
            XCTAssertFalse(item.text.unicodeScalars.contains("\u{FEFF}"))
            XCTAssertFalse(item.text.unicodeScalars.contains("\u{0007}"))
        }
        XCTAssertTrue(items[0].text.contains("⟨U+202E⟩"))
        XCTAssertTrue(items[2].text.contains("1. ⌘A") && items[2].text.contains("2. ⇧⌘Q"), "every key, in order: \(items[2].text)")
        XCTAssertTrue(items[2].text.contains("cmd + shift + q") || items[2].text.contains("shift + cmd + q"), "named as well as drawn: \(items[2].text)")
        XCTAssertEqual(items[2].lines, 2)
        // A rule that needs no approval and has no conditions shows nothing, as before.
        XCTAssertEqual(ApprovalDisplay.items(Rule(name: "R", trigger: tap, actions: [.hideFrontApp])), [])
    }

    // MARK: - The editor

    func testADraftKeepsEveryConditionAndSavesThemAsTheyAre() {
        let rule = Rule(name: "R", trigger: shortcut("j"), actions: [.hideFrontApp], conditions: [on("a"), off("b")])
        var draft = RuleDraft(rule: rule)
        XCTAssertEqual(draft.conditions.map(\.condition), rule.conditions)
        XCTAssertEqual(draft.rule, rule, "nothing lost or changed by a save without an edit")
        XCTAssertTrue(draft.sameContent(as: rule))
        let added = draft.addCondition(variable: "c")
        XCTAssertFalse(draft.sameContent(as: rule))
        draft.updateCondition(id: added) { _ in RuleCondition(variable: "c", isNegated: true, value: "mid") }
        XCTAssertEqual(draft.rule?.conditions.last, RuleCondition(variable: "c", isNegated: true, value: "mid"))
        // Blanks at an end are a problem to fix, never trimmed behind the user's back: the action that sets "c" would stop matching it.
        draft.updateCondition(id: added) { _ in RuleCondition(variable: " c ", isNegated: true, value: "mid") }
        XCTAssertFalse(draft.canSave)
        XCTAssertNil(draft.rule)
        draft.updateCondition(id: added) { _ in RuleCondition(variable: "c", isNegated: true, value: "mid ") }
        XCTAssertFalse(draft.canSave)
        draft.updateCondition(id: added) { _ in RuleCondition(variable: "c", isNegated: true, value: "mid") }
        draft.removeCondition(id: added)
        XCTAssertEqual(draft.rule, rule)
        // The condition ids of a draft made twice from one rule agree, so the list keeps its views.
        XCTAssertEqual(RuleDraft(rule: rule).conditions.map(\.id), RuleDraft(rule: rule).conditions.map(\.id))
        XCTAssertEqual(Set(draft.conditions.map(\.id)).count, 2)
    }

    func testADraftWithAnIncompleteConditionOrActionCannotBeSaved() {
        var draft = RuleDraft(name: "R", trigger: tap, actions: [DraftAction(action: .hideFrontApp)])
        let id = draft.addCondition()
        XCTAssertEqual(draft.problems.count, 1)
        guard case .condition(let problemID, 1, let message) = draft.problems[0] else { return XCTFail("\(draft.problems)") }
        XCTAssertEqual(problemID, id)
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(draft.rule)
        draft.updateCondition(id: id) { _ in RuleCondition(variable: String(repeating: "x", count: 41)) }
        XCTAssertFalse(draft.canSave)
        draft.updateCondition(id: id) { _ in RuleCondition(variable: "ok", value: "  ") }
        XCTAssertFalse(draft.canSave)
        draft.updateCondition(id: id) { _ in RuleCondition(variable: "ok") }
        XCTAssertTrue(draft.canSave)
        for kind in [ActionKind.setVariable, .toggleVariable, .pressKeys] {
            XCTAssertNotNil(ActionCatalog.problem(in: kind.makeDefault()), "\(kind) starts incomplete")
        }
        XCTAssertNil(ActionCatalog.problem(in: .setVariable(name: "mode", value: "on")))
        XCTAssertNotNil(ActionCatalog.problem(in: .setVariable(name: "mode", value: "")))
        XCTAssertNotNil(ActionCatalog.problem(in: .pressKeys(combos: [])))
        XCTAssertNotNil(ActionCatalog.problem(in: .pressKeys(combos: (0..<33).map { _ in KeyCombo(key: "a", modifiers: []) })))
        XCTAssertNil(ActionCatalog.problem(in: .pressKeys(combos: (0..<32).map { _ in KeyCombo(key: "a", modifiers: []) })))
        XCTAssertNotNil(ActionCatalog.problem(in: .setVariable(name: " mode ", value: "on")), "blanks at an end are fixed by the user")
        XCTAssertNotNil(ActionCatalog.problem(in: .setVariable(name: "mode", value: "on ")))
        XCTAssertNotNil(ActionCatalog.problem(in: .toggleVariable(name: "mode\n")))
        XCTAssertNil(ActionCatalog.problem(in: .setVariable(name: "my mode", value: "very on")), "blanks inside are fine")
        XCTAssertEqual(Action.setVariable(name: " mode ", value: " on ").trimmedForSaving, .setVariable(name: " mode ", value: " on "), "never trimmed")
    }

    func testTheSentenceSaysWhile() {
        let rule = Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [on("navigation"), off("insert")])
        XCTAssertEqual(rule.sentence, "When 3-finger tap in any app while “navigation” is “on” and “insert” is not “on”, do Hide app")
        XCTAssertEqual(Rule(name: "R", trigger: tap, actions: [.hideFrontApp]).sentence, "When 3-finger tap in any app, do Hide app")
        let sentence = RuleSentence(RuleDraft(rule: rule))
        XCTAssertEqual(sentence.segments.filter { $0.argument != nil }.count, 4, "all four values can be set in bold")
    }

    func testTheNewActionsAreSearchableAndTitled() {
        XCTAssertTrue(ActionCatalog.search("macro").contains(.pressKeys))
        XCTAssertTrue(ActionCatalog.search("mode").contains(.setVariable))
        XCTAssertTrue(ActionCatalog.search("toggle").contains(.toggleVariable))
        XCTAssertEqual(ActionKind.setVariable.category, .modes)
        XCTAssertEqual(Action.setVariable(name: "nav", value: "on").title, "Set “nav” to “on”")
        XCTAssertEqual(Action.toggleVariable(name: "nav").title, "Switch “nav” on or off")
        XCTAssertEqual(Action.pressKeys(combos: [KeyCombo(key: "a", modifiers: [.cmd]), KeyCombo(key: "b", modifiers: [])]).title, "Press ⌘A B in turn")
        XCTAssertEqual(Action.setVariable(name: "n", value: "v").variableName, "n")
        XCTAssertEqual(Action.setVariable(name: "n", value: "v").withVariableValue("w").variableValue, "w")
        XCTAssertEqual(Action.toggleVariable(name: "n").withVariableName("m").variableName, "m")
        XCTAssertEqual(VariableNames.offered(in: [Rule(name: "x", trigger: tap, actions: [.toggleVariable(name: "b")], conditions: [on("a")])]), ["a", "b"])
    }

    // MARK: - Warnings (ADR-0053 point 5, #108)

    private func draft(_ trigger: Trigger, conditions: [RuleCondition] = [], actions: [Action] = [.hideFrontApp]) -> RuleDraft {
        RuleDraft(name: "Draft", trigger: trigger, actions: actions.map { DraftAction(action: $0) },
                  conditions: conditions.map { DraftCondition(condition: $0) })
    }

    func testTheSameTriggerWarningStaysSilentWhenConditionsCanNeverHoldTogether() {
        let other = Rule(name: "Other", trigger: shortcut("j", [.cmd]), actions: [.hideFrontApp], conditions: [on("nav")])
        let sameTrigger: (RuleWarning) -> Bool = { if case .sameTrigger = $0 { return true } else { return false } }
        func warns(_ conditions: [RuleCondition]) -> Bool {
            RuleWarnings.check(draft(shortcut("j", [.cmd]), conditions: conditions), against: [other]).contains(where: sameTrigger)
        }
        XCTAssertTrue(warns([]), "no conditions: it meets the other whenever that one holds")
        XCTAssertTrue(warns([on("nav")]))
        XCTAssertTrue(warns([on("other")]), "different variables can both hold")
        XCTAssertFalse(warns([off("nav")]), "is on against is not on")
        XCTAssertFalse(warns([RuleCondition(variable: "nav", value: "off")]), "on against off")
        // Both sides: the other rule's editor shows it as well.
        let mine = Rule(name: "Mine", trigger: shortcut("j", [.cmd]), actions: [.hideFrontApp], conditions: [on("nav")])
        let theirs = draft(shortcut("j", [.cmd]))
        XCTAssertTrue(RuleWarnings.check(theirs, against: [mine]).contains(where: sameTrigger))
        XCTAssertTrue(RuleWarnings.check(RuleDraft(rule: mine), against: [Rule(name: "Plain", trigger: shortcut("j", [.cmd]), actions: [.hideFrontApp])]).contains(where: sameTrigger))
    }

    func testAPlainKeyWithConditionsSaysWhile() {
        XCTAssertTrue(RuleWarnings.check(draft(shortcut("j")), against: []).contains(.plainKey))
        let conditional = RuleWarnings.check(draft(shortcut("j"), conditions: [on("nav")]), against: [])
        XCTAssertTrue(conditional.contains(.plainKeyWhile))
        XCTAssertFalse(conditional.contains(.plainKey))
        XCTAssertTrue(RuleWarning.plainKeyWhile.message.contains("while"))
    }

    func testVariablesThatAreNeverSetOrNeverTestedAreWarnedAbout() {
        let setter = Rule(name: "Setter", trigger: shortcut("n", [.ctrl]), actions: [.toggleVariable(name: "nav")])
        let tester = Rule(name: "Tester", trigger: shortcut("j"), actions: [.hideFrontApp], conditions: [on("nav")])
        // A condition on a variable that nothing sets.
        XCTAssertTrue(RuleWarnings.check(draft(tap, conditions: [on("nav")]), against: []).contains(.variableNeverSet(variable: "nav")))
        XCTAssertFalse(RuleWarnings.check(draft(tap, conditions: [on("nav")]), against: [setter]).contains(.variableNeverSet(variable: "nav")))
        XCTAssertFalse(RuleWarnings.check(draft(tap, conditions: [on("nav")], actions: [.toggleVariable(name: "nav")]), against: []).contains(.variableNeverSet(variable: "nav")), "its own action counts")
        XCTAssertFalse(RuleWarnings.check(draft(tap, conditions: [RuleCondition(variable: "nav", value: "off")]), against: []).contains(.variableNeverSet(variable: "nav")), "is off holds for a variable nobody sets")
        XCTAssertTrue(RuleWarnings.check(draft(tap, conditions: [RuleCondition(variable: "nav", isNegated: true, value: "off")]), against: []).contains(.variableNeverSet(variable: "nav")))
        // A variable set and never tested.
        let sets = draft(tap, actions: [.setVariable(name: "nav", value: "on")])
        XCTAssertTrue(RuleWarnings.check(sets, against: []).contains(.variableNeverTested(variable: "nav")))
        XCTAssertFalse(RuleWarnings.check(sets, against: [tester]).contains(.variableNeverTested(variable: "nav")))
        XCTAssertFalse(RuleWarnings.check(RuleDraft(rule: setter), against: [tester]).contains(.variableNeverTested(variable: "nav")))
        // A rule that is off tests and sets nothing.
        var disabled = tester
        disabled.enabled = false
        XCTAssertTrue(RuleWarnings.check(sets, against: [disabled]).contains(.variableNeverTested(variable: "nav")))
        // Conditions that contradict.
        XCTAssertTrue(RuleWarnings.check(draft(tap, conditions: [on("a"), RuleCondition(variable: "a", value: "b")]), against: []).contains(.conditionsNeverHold))
        for warning in [RuleWarning.variableNeverSet(variable: "n"), .variableNeverTested(variable: "n"), .conditionsNeverHold] {
            XCTAssertFalse(warning.message.isEmpty)
        }
    }
}

private extension VariableValues {
    mutating func toggleResult(_ name: String) -> String {
        toggle(name)
        return value(of: name)
    }
}

/// Flags shared by a few threads of one test.
private final class Atomic2: @unchecked Sendable {
    private let lock = NSLock()
    private var isDone = false
    private var isTorn = false
    var done: Bool { lock.lock(); defer { lock.unlock() }; return isDone }
    var torn: Bool { lock.lock(); defer { lock.unlock() }; return isTorn }
    func finish() { lock.lock(); isDone = true; lock.unlock() }
    func flag() { lock.lock(); isTorn = true; lock.unlock() }
}
