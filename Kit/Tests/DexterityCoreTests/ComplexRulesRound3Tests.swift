import XCTest
@testable import DexterityCore

/// Round 3 of #108 (ADR-0053 points 1 and 2): where the word "conditions" may be, what a name or value may hold, look-alike letters,
/// the choice of "Set variable", and a recording of a key in a list that changed.
final class ComplexRulesRound3Tests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - 1. The word "conditions" in one place only

    private func file(_ rule: Any) throws -> RuleFile {
        let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "profile": "default", "rules": [rule]])
        return try JSONDecoder().decode(RuleFile.self, from: data)
    }

    private var plain: [String: Any] {
        ["name": "R", "trigger": ["keyboardShortcut": ["combo": ["key": "j", "modifiers": ["cmd"]]]],
         "actions": [["runShell": ["command": "echo conditions and conditional and condition"]], ["hideFrontApp": [String: Any]()]]]
    }

    private var conditional: [String: Any] {
        ["name": "R",
         "trigger": ["conditional": ["trigger": ["keyboardShortcut": ["combo": ["key": "j", "modifiers": ["cmd"]]]],
                                     "conditions": [["variable": "a", "is": "on"]]]],
         "actions": [["hideFrontApp": [String: Any]()], ["setVariable": ["name": "a", "value": "off"]]]]
    }

    /// Every object in the JSON, as the path of keys (and "#" for an array element) that leads to it.
    private func objectPaths(_ node: Any, _ path: [String] = []) -> [[String]] {
        if let object = node as? [String: Any] {
            var found = [path]
            for (key, value) in object { found += objectPaths(value, path + [key]) }
            return found
        }
        if let array = node as? [Any] { return array.flatMap { objectPaths($0, path + ["#"]) } }
        return []
    }

    private func inserting(_ key: String, _ value: Any, into root: [String: Any], at path: [String]) -> [String: Any] {
        func go(_ node: Any, _ rest: ArraySlice<String>) -> Any {
            if rest.isEmpty {
                var object = node as! [String: Any]
                object[key] = value
                return object
            }
            if let object = node as? [String: Any] {
                var copy = object
                copy[rest.first!] = go(object[rest.first!]!, rest.dropFirst())
                return copy
            }
            let array = node as! [Any]
            // "#" is an element of the array: the first one the rest of the path leads into.
            func leads(_ node: Any, _ rest: ArraySlice<String>) -> Bool {
                guard let first = rest.first else { return node is [String: Any] }
                if let object = node as? [String: Any], let next = object[first] { return leads(next, rest.dropFirst()) }
                if first == "#", let items = node as? [Any] { return items.contains { leads($0, rest.dropFirst()) } }
                return false
            }
            var copy = array
            let index = array.firstIndex { leads($0, rest.dropFirst()) } ?? 0
            copy[index] = go(array[index], rest.dropFirst())
            return copy
        }
        return go(root, path[...]) as! [String: Any]
    }

    func testTheWordConditionsIsRefusedAnywhereButItsOnePlace() throws {
        let spellings = ["condition", "conditions", "conditional", "Condition", "CONDITIONS", "Conditional", "cOnDiTiOnS", "CONDITIONAL"]
        let values: [Any] = [1, "x", [Any](), [String: Any](), [["variable": "a", "is": "on"]], ["trigger": ["trackpadTap": ["fingers": 3]], "conditions": []]]
        var random = Generator(state: 108_108)
        for base in [plain, conditional] {
            for _ in 0..<600 {
                let paths = objectPaths(base)
                let path = paths[Int(random.next() % UInt64(paths.count))]
                let key = spellings[Int(random.next() % UInt64(spellings.count))]
                let value = values[Int(random.next() % UInt64(values.count))]
                // The two places the word is meant to be, spelled exactly so, are not misplaced (the base has them already).
                if (path == ["trigger"] && key == "conditional") || (path == ["trigger", "conditional"] && key == "conditions") { continue }
                let rule = inserting(key, value, into: base, at: path)
                let read = try file(rule)
                XCTAssertEqual(read.rules, [], "\(key) at \(path)")
                XCTAssertEqual(read.unreadableRules.count, 1, "\(key) at \(path)")
                XCTAssertTrue(read.unreadableRules.first?.reason.contains("only allowed as") ?? false, "\(key) at \(path): \(read.unreadableRules.first?.reason ?? "")")
            }
        }
    }

    func testTheOnePlaceStillWorksAndOtherUnknownKeysAreReadAsOnMain() throws {
        XCTAssertEqual(try file(conditional).rules.first?.conditions, [RuleCondition(variable: "a")])
        XCTAssertEqual(try file(plain).rules.count, 1, "the word in a shell command, a value, is no key")
        var random = Generator(state: 7)
        for _ in 0..<200 {
            let paths = objectPaths(plain).filter { $0 != ["trigger"] }
            let path = paths[Int(random.next() % UInt64(paths.count))]
            let rule = inserting("notes", "x", into: plain, at: path)
            XCTAssertEqual(try file(rule).rules.count, 1, "an unknown key at \(path) stays harmless")
        }
        // Spelled differently at the allowed places: refused.
        var wrong = conditional
        wrong["trigger"] = ["Conditional": (conditional["trigger"] as! [String: Any])["conditional"]!]
        XCTAssertEqual(try file(wrong).rules, [])
    }

    // MARK: - 2. Names and values

    /// The same rule written another way, from the sentence of the ADR: letters Lu Ll Lt Lo and digits Nd; marks Mn Mc right after a
    /// letter (or its marks), at most 2; single spaces inside; `- _ . : / +`; ' ’ ʼ between two letters; nothing hidden; 40
    /// characters and 120 scalars.
    private func oracle(_ text: String) -> Bool {
        let nfc = text.precomposedStringWithCanonicalMapping
        let scalars = Array(nfc.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= 120, nfc.count <= 40 else { return false }
        func category(_ i: Int) -> Unicode.GeneralCategory { scalars[i].properties.generalCategory }
        func isLetter(_ i: Int) -> Bool { [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter].contains(category(i)) }
        func isMark(_ i: Int) -> Bool { category(i) == .nonspacingMark || category(i) == .spacingMark }
        // Hidden = shown as a code point. (A right-to-left letter is wrapped in an isolate mark, which is no hiding: Hebrew and Arabic names are fine.)
        func hidden(_ i: Int) -> Bool {
            if isMark(i) {
                // A mark is judged on its own letter (a mark of an Arabic letter under a Latin one is another matter).
                var base = i - 1
                while base >= 0, [.nonspacingMark, .spacingMark].contains(scalars[base].properties.generalCategory) { base -= 1 }
                guard base >= 0 else { return true }
                return VisibleText.make(String(scalars[base]) + String(scalars[i])).text.contains("⟨U+")
            }
            return VisibleText.make("a" + String(scalars[i]) + "a").text.contains("⟨U+")
        }
        var marks = 0
        for i in scalars.indices {
            let ch = scalars[i]
            if ch == " " {
                if i == 0 || i == scalars.count - 1 || scalars[i - 1] == " " || scalars[i + 1] == " " { return false }
                marks = 0
            } else if "-_.:/+".unicodeScalars.contains(ch) {
                marks = 0
            } else if ch == "'" || ch == "\u{2019}" || ch == "\u{02BC}" {
                guard i > 0, i + 1 < scalars.count, isLetter(i + 1) else { return false }
                // The one before is a letter or one of its marks.
                guard isLetter(i - 1) || (isMark(i - 1) && marksBelongToALetter(scalars, before: i)) else { return false }
                marks = 0
            } else if isLetter(i) || category(i) == .decimalNumber {
                if hidden(i) { return false }
                marks = 0
            } else if isMark(i) {
                guard i > 0, isLetter(i - 1) || isMark(i - 1) else { return false }
                marks += 1
                if marks > 2 { return false }
                if hidden(i) { return false }
            } else {
                return false
            }
        }
        return true
    }

    /// Walking back from a mark: the run of marks starts on a letter.
    private func marksBelongToALetter(_ scalars: [Unicode.Scalar], before index: Int) -> Bool {
        var i = index - 1
        while i >= 0, [.nonspacingMark, .spacingMark].contains(scalars[i].properties.generalCategory) { i -= 1 }
        guard i >= 0 else { return false }
        return [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter].contains(scalars[i].properties.generalCategory)
    }

    func testTheExamplesOfTheRule() {
        for text in ["п’ять", "об'єкт", "l’édition", "aujourd’hui", "don't", "Привіт світ", "日本語", "a-b_c.d:e/f+g", "e\u{0301}", "x1"] {
            XCTAssertTrue(VariableRules.isValid(text), text)
        }
        // Spelled with ʼ U+02BC between letters too.
        XCTAssertTrue(VariableRules.isValid("п\u{02BC}ять"))
        for text in ["a\u{201C}b", "a\u{201D}b", "a\u{2018}b", "a\u{201B}b", "a\u{FF07}b", "a\u{2032}b", "a\u{00B4}b", "a\u{0060}b", "a\u{034F}b", "a\u{FE0F}b", "a\u{3164}b",
                     "a\u{FFA0}b", "a\u{17B4}b", "\u{0301}a", "1\u{0301}", "x\u{0301}\u{0302}\u{0303}", "'a", "a'", "a''b", "a' b", "a'1", "1'a", "a\u{02B0}b", "a\u{02BB}b",
                     "a  b", " a", "a "] {
            XCTAssertFalse(VariableRules.isValid(text), text.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        }
        XCTAssertTrue(VariableRules.isValid("x\u{0301}\u{0302}"), "two marks on a letter")
        XCTAssertTrue(VariableRules.isValid("a\u{0301}\u{0302}\u{0303}"), "a with acute is one letter after normalization, so two marks follow it")
        XCTAssertFalse(VariableRules.isValid(String(repeating: "a", count: 41)))
        XCTAssertTrue(VariableRules.isValid(String(repeating: "a", count: 40)))
        // 40 characters that take more than 120 scalars: letters with two marks each can reach 120 only at 40; a long Mn chain is refused already.
        XCTAssertFalse(VariableRules.isValid(String(repeating: "\u{0D95}\u{0DCA}\u{0DCF}\u{0DD0}", count: 40)))
    }

    func testTheRuleAgainstAPlainOracleOnRandomScalars() {
        var random = Generator(state: 20_261_222)
        let pool: [Unicode.Scalar] = Array("abcXYZé日本п’'ʼ -_.:/+019\u{0301}\u{0302}\u{0DCA}\u{034F}\u{FE0F}\u{200B}\u{3164}\u{201D}\u{00A0}\n\u{02B0}ǅ".unicodeScalars)
        func randomScalar() -> Unicode.Scalar {
            if random.next() % 3 == 0 { return pool[Int(random.next() % UInt64(pool.count))] }
            while true {
                let value = UInt32(random.next() % 0x110000)
                if let scalar = Unicode.Scalar(value) { return scalar }
            }
        }
        var valid = 0
        for round in 0..<40_000 {
            let length = 1 + Int(random.next() % 7)
            var text = ""
            for _ in 0..<length { text.unicodeScalars.append(randomScalar()) }
            // Letters around, so the rules about between and after can be reached.
            if random.next() % 2 == 0 { text = "a" + text + "b" }
            let expected = oracle(text)
            if expected { valid += 1 }
            XCTAssertEqual(VariableRules.isValid(text), expected, "round \(round): \(text.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        XCTAssertGreaterThan(valid, 2000, "the property reaches valid names too")
        // Long ones.
        for count in [39, 40, 41, 60] {
            let text = String(repeating: "é", count: count)
            XCTAssertEqual(VariableRules.isValid(text), oracle(text))
        }
    }

    func testTheSameWordTypedTwoWaysIsOneVariable() {
        let composed = "caf\u{00E9}", decomposed = "cafe\u{0301}"
        XCTAssertTrue(VariableRules.isValid(decomposed))
        var values = VariableValues()
        values.set(composed, to: "on")
        XCTAssertEqual(values.value(of: decomposed), "on", "the lookup")
        XCTAssertEqual(VariableNames.mentioned(in: [Rule(name: "a", trigger: .trackpadTap(fingers: 3), actions: [.toggleVariable(name: composed)]),
                                                    Rule(name: "b", trigger: .trackpadTap(fingers: 2), actions: [.toggleVariable(name: decomposed)])]).count, 1, "mentioned")
        func print(_ name: String) -> RuleFingerprint {
            Rule(name: "R", trigger: .trackpadTap(fingers: 3), actions: [.sendShortcut(combo: KeyCombo(key: "a", modifiers: [])), .toggleVariable(name: name), .setVariable(name: name, value: name)],
                 conditions: [RuleCondition(variable: name, value: name)]).fingerprint
        }
        XCTAssertEqual(print(composed), print(decomposed), "the fingerprint")
        let other = Rule(name: "O", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp], conditions: [RuleCondition(variable: decomposed)])
        XCTAssertTrue(RuleWarnings.check(RuleDraft(name: "D", trigger: .trackpadTap(fingers: 2), actions: [DraftAction(action: .toggleVariable(name: composed))]), against: [other])
            .allSatisfy { if case .variableNeverTested = $0 { return false } else { return true } }, "warnings: the other rule tests it")
    }

    // MARK: - 3. The message names the character

    func testTheMessageNamesTheFirstCharacterThatIsNotAllowed() {
        let quote = ActionCatalog.variableProblem(name: "ab\u{201D}cd\u{201C}")
        XCTAssertEqual(quote, ActionCatalog.charactersProblem("\u{201D}"))
        XCTAssertTrue(quote?.contains("U+201D") ?? false, quote ?? "")
        let hidden = ActionCatalog.variableProblem(name: "a\u{200B}b")
        XCTAssertTrue(hidden?.contains("U+200B") ?? false)
        XCTAssertTrue(hidden?.contains("⟨U+200B⟩") ?? false, "an invisible one is shown as a code point: \(hidden ?? "")")
        XCTAssertTrue(ActionCatalog.variableProblem(name: "x\u{0301}\u{0302}\u{0303}")?.contains("U+0303") ?? false, "the third mark")
        XCTAssertTrue(ActionCatalog.valueProblem("x  y")?.contains("U+0020") ?? false, "the second space")
    }

    // MARK: - 4. Look-alike letters

    func testAWordMixingAlphabetsIsMarkedAndLookAlikesAreWarnedAbout() {
        XCTAssertTrue(VariableRules.mixesAlphabets("p\u{0430}ss"))  // Cyrillic а in a Latin word
        XCTAssertTrue(VariableRules.mixesAlphabets("\u{03BF}k"))
        XCTAssertFalse(VariableRules.mixesAlphabets("pass"))
        XCTAssertFalse(VariableRules.mixesAlphabets("пароль 1"))
        XCTAssertTrue(VariableRules.mixesAlphabets("日本語 abc"), "Latin with any other script")
        let tap = Trigger.trackpadTap(fingers: 3)
        let rule = Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [RuleCondition(variable: "p\u{0430}ss")])
        let item = ApprovalDisplay.items(rule).first
        XCTAssertEqual(item?.mixesAlphabets, true)
        XCTAssertFalse(ApprovalDisplay.mixesAlphabetsNote.isEmpty)
        XCTAssertEqual(ApprovalDisplay.items(Rule(name: "R", trigger: tap, actions: [.hideFrontApp], conditions: [RuleCondition(variable: "pass")])).first?.mixesAlphabets, false)
        let setter = Rule(name: "S", trigger: .trackpadTap(fingers: 2), actions: [.toggleVariable(name: "pass")])
        let warnings = RuleWarnings.check(RuleDraft(rule: rule), against: [setter])
        XCTAssertTrue(warnings.contains(.variableLooksAlike(name: "p\u{0430}ss", other: "pass")))
        XCTAssertFalse(RuleWarnings.check(RuleDraft(rule: setter), against: [Rule(name: "O", trigger: tap, actions: [.hideFrontApp], conditions: [RuleCondition(variable: "pass")])])
            .contains { if case .variableLooksAlike = $0 { return true } else { return false } })
    }

    // MARK: - 5. The choice of "Set variable"

    func testTheChoiceIsItsOwnStateAndTypingNeverJumpsToOnOrOff() {
        // Starts from the value.
        XCTAssertEqual(VariableValueChoice(value: "on").kind, .on)
        XCTAssertEqual(VariableValueChoice(value: "off").kind, .off)
        XCTAssertEqual(VariableValueChoice(value: "insert").kind, .other)
        XCTAssertEqual(VariableValueChoice(value: "o").kind, .other, "coming back with a value that is neither")
        // "insert" replaced by typing "one", letter by letter: always "Another value".
        var choice = VariableValueChoice(value: "insert")
        for text in ["", "o", "on", "one"] {
            choice.edited()
            XCTAssertEqual(choice.kind, .other, "typed \"\(text)\"")
        }
        // The same for "offline", which passes through "off".
        choice = VariableValueChoice(value: "insert")
        for text in ["o", "of", "off", "offl", "offline"] {
            choice.edited()
            XCTAssertEqual(choice.kind, .other, "typed \"\(text)\"")
        }
        // Typing exactly "on" stays another value: only a pick changes it.
        choice = VariableValueChoice(value: "x")
        choice.edited()
        XCTAssertEqual(choice.kind, .other)
        XCTAssertEqual(choice.pick(.on, current: "on"), "on")
        XCTAssertEqual(choice.kind, .on)
        XCTAssertEqual(choice.pick(.other, current: "on"), "", "from On to another value starts empty, to be typed")
        XCTAssertEqual(choice.kind, .other)
        XCTAssertEqual(choice.pick(.other, current: "insert"), "insert", "a value that is there is kept")
        XCTAssertEqual(choice.pick(.off, current: "insert"), "off")
        XCTAssertEqual(choice.kind, .off)

        // #129: the value put back from outside (Revert, a reload) is shown for what it is.
        choice = VariableValueChoice(value: "x")
        XCTAssertEqual(choice.pick(.on, current: "x"), "on")
        XCTAssertEqual(choice.kind(showing: "on"), .on)
        XCTAssertEqual(choice.kind(showing: "x"), .other)
        choice.edited(to: "of")
        XCTAssertEqual(choice.kind(showing: "of"), .other)
        XCTAssertEqual(choice.kind(showing: "off"), .off)
    }

    // MARK: - 6. A recording of a key in a list that changed

    func testARecordingEndsWhenTheListChangesForAnyReasonAndItsNoticeIsFoundForTheAction() {
        let a = KeyCombo(key: "a", modifiers: []), b = KeyCombo(key: "b", modifiers: [])
        let rule = Rule(name: "R", trigger: .trackpadTap(fingers: 3), actions: [.pressKeys(combos: [a, b])])
        var draft = RuleDraft(rule: rule)
        let id = draft.actions[0].id
        let target = RuleEditorSession.RecordingTarget.keyInSequence(ruleID: rule.id, actionID: id, index: 1, keys: [a, b])
        XCTAssertFalse(target.isStale(in: draft))
        draft.updateAction(id: id) { $0.withKeyCombos([a]) }
        XCTAssertTrue(target.isStale(in: draft), "a key removed")
        draft.updateAction(id: id) { $0.withKeyCombos([a, b]) }
        XCTAssertFalse(target.isStale(in: draft), "the same list again")
        draft.removeAction(id: id)
        XCTAssertTrue(target.isStale(in: draft), "the action gone")
        XCTAssertTrue(target.isStale(in: nil), "the rule gone")
        XCTAssertFalse(RuleEditorSession.RecordingTarget.trigger(ruleID: rule.id).isStale(in: nil))
        // The notice of the old list is found by the action, under the new list's rows.
        let newer = RuleEditorSession.RecordingTarget.keyInSequence(ruleID: rule.id, actionID: id, index: 0, keys: [a])
        XCTAssertTrue(target.isForSameAction(as: newer))
        XCTAssertFalse(target.isForSameAction(as: .keyInSequence(ruleID: rule.id, actionID: UUID(), index: 1, keys: [a, b])))
        XCTAssertFalse(target.isForSameAction(as: .trigger(ruleID: rule.id)))
    }
}
