import XCTest
@testable import DexterityCore

/// A rule this version cannot read is skipped, never run, and saved back unchanged (#21, ADR-0030).
final class UnreadableRuleTests: XCTestCase {
    private let idA = "00000000-0000-0000-0000-00000000000A"
    private let idB = "00000000-0000-0000-0000-00000000000B"
    private let idC = "00000000-0000-0000-0000-00000000000C"

    /// Written with every key, as the app writes it, so saving it back gives the same JSON.
    private func good(_ id: String, _ name: String) -> String {
        #"{"id": "\#(id)", "name": "\#(name)", "enabled": true, "allowExternalRun": false, "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]}"#
    }

    /// An unknown tap zone, as written by a newer version.
    private let futureZone = #"{"id": "00000000-0000-0000-0000-0000000000FF", "name": "Future", "trigger": {"trackpadTap": {"fingers": 4, "zone": "middle"}}, "actions": [{"quitFrontApp": {}}], "allowExternalRun": true}"#

    private func file(_ rules: [String], extra: String = "") -> String {
        #"{"schemaVersion": 1, "profile": "default", \#(extra)"rules": [\#(rules.joined(separator: ", "))]}"#
    }

    private func decode(_ text: String) throws -> RuleFile {
        try JSONDecoder().decode(RuleFile.self, from: Data(text.utf8))
    }

    /// The encoded file as plain JSON values, so key order and spacing do not matter.
    private func json(_ file: RuleFile) throws -> RawJSON {
        try JSONDecoder().decode(RawJSON.self, from: JSONEncoder().encode(file))
    }

    private func json(_ text: String) throws -> RawJSON {
        try JSONDecoder().decode(RawJSON.self, from: Data(text.utf8))
    }

    private func rulesArray(_ value: RawJSON) -> [RawJSON] {
        guard case .object(let object) = value, case .array(let rules)? = object["rules"] else { return [] }
        return rules
    }

    private func name(_ value: RawJSON) -> String? {
        guard case .object(let object) = value, case .string(let name)? = object["name"] else { return nil }
        return name
    }

    // MARK: - Reading

    func testAnUnreadableRuleIsSkippedAndTheOthersAreRead() throws {
        let decoded = try decode(file([good(idA, "A"), futureZone, good(idB, "B")]))
        XCTAssertEqual(decoded.rules.map(\.name), ["A", "B"])
        XCTAssertEqual(decoded.unreadableRules.count, 1)
        let skipped = decoded.unreadableRules[0]
        XCTAssertEqual(skipped.position, 1)
        XCTAssertEqual(skipped.name, "Future")
        XCTAssertEqual(skipped.reason, "trigger.trackpadTap.zone: unknown or invalid value")
        XCTAssertEqual(skipped.summary, "Rule 2 “Future”: trigger.trackpadTap.zone: unknown or invalid value")
        XCTAssertFalse(decoded.rules.contains { $0.name == "Future" }, "never read as a whole-trackpad tap")
    }

    func testOneUnknownActionSkipsTheWholeRule() throws {
        let halfKnown = #"{"name": "Half", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}, {"teleport": {}}]}"#
        let decoded = try decode(file([halfKnown]))
        XCTAssertEqual(decoded.rules, [], "never run half a rule")
        XCTAssertEqual(decoded.unreadableRules.map(\.reason), ["actions[1]: unknown or invalid value"])
    }

    func testUnknownTriggerAndMissingTriggerAreSkipped() throws {
        let unknown = #"{"name": "U", "trigger": {"pencilSqueeze": {}}, "actions": []}"#
        let missing = #"{"name": "M", "actions": []}"#
        let decoded = try decode(file([unknown, missing, good(idA, "A")]))
        XCTAssertEqual(decoded.rules.map(\.name), ["A"])
        XCTAssertEqual(decoded.unreadableRules.map(\.summary), [
            "Rule 1 “U”: trigger: unknown or invalid value",
            "Rule 2 “M”: trigger: missing"
        ])
    }

    func testAnUnreadableAppFilterNeverBecomesABroaderRule() throws {
        // A string instead of a list: reading it as "no filter" would make the rule work in every app.
        let wrongFilter = #"{"name": "Only Safari", "trigger": {"trackpadTap": {"fingers": 3}}, "onlyInApps": "com.apple.Safari", "actions": [{"quitFrontApp": {}}]}"#
        let decoded = try decode(file([wrongFilter]))
        XCTAssertEqual(decoded.rules, [])
        XCTAssertEqual(decoded.unreadableRules.map(\.reason), ["onlyInApps: unknown or invalid value"])
    }

    func testARuleThatIsNotAnObjectAndARuleWithoutNameAreKept() throws {
        let noName = #"{"trigger": {"trackpadTap": {"fingers": 4, "zone": "middle"}}, "actions": []}"#
        let decoded = try decode(file(["42", noName, good(idA, "A")]))
        XCTAssertEqual(decoded.rules.map(\.name), ["A"])
        XCTAssertEqual(decoded.unreadableRules.map(\.summary), [
            "Rule 1: unknown or invalid value",
            "Rule 2: trigger.trackpadTap.zone: unknown or invalid value"
        ])
        XCTAssertEqual(try json(decoded), try json(file(["42", noName, good(idA, "A")])))
    }

    func testReasonsNeverQuoteValuesFromTheFile() throws {
        // ADR-0015: recorded keys and script contents never reach the status.
        let badShell = #"{"name": "S", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"runShell": {"cmd": "echo SECRET-SCRIPT"}}]}"#
        let badScript = #"{"name": "A", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"runAppleScript": {"source": 7}}, {"SECRET-ACTION": {"x": "SECRET-ARG"}}]}"#
        let badKey = #"{"name": "K", "trigger": {"keyboardShortcut": {"combo": {"key": "q", "modifiers": ["SECRET-MODIFIER"]}}}, "actions": []}"#
        let decoded = try decode(file([badShell, badScript, badKey]))
        XCTAssertEqual(decoded.unreadableRules.count, 3)
        for summary in decoded.unreadableRules.map(\.summary) {
            XCTAssertFalse(summary.contains("SECRET"), summary)
        }
    }

    func testALongNameIsShortened() throws {
        let long = String(repeating: "n", count: 200)
        let decoded = try decode(file([#"{"name": "\#(long)", "actions": []}"#]))
        XCTAssertEqual(decoded.unreadableRules[0].name?.count, 61)
    }

    func testNamesAreOneLineAndBlankIsNoName() throws {
        let decoded = try decode(file([
            #"{"name": "  Quit\napp\t\u0007now\r\n ", "actions": []}"#,
            #"{"name": "   ", "actions": []}"#,
            #"{"name": "\n\u0000", "actions": []}"#,
            #"{"name": 5, "actions": []}"#
        ]))
        XCTAssertEqual(decoded.unreadableRules.map(\.name), ["Quit app now", nil, nil, nil])
        XCTAssertEqual(decoded.unreadableRules.map(\.summary), [
            "Rule 1 “Quit app now”: trigger: missing",
            "Rule 2: trigger: missing",
            "Rule 3: trigger: missing",
            "Rule 4: name: unknown or invalid value"
        ])
    }

    // MARK: - Numbers and odd elements

    func testNumbersKeepTheirValue() throws {
        let numbers = #"{"name": "N", "trigger": {"futureTrigger": {"min": \#(Int.min), "max": \#(Int.max), "umax": \#(UInt64.max), "one": 1.0, "half": 0.5}}, "actions": []}"#
        let decoded = try decode(file([numbers]))
        guard case .object(let rule)? = decoded.unreadableRules.first?.json,
              case .object(let trigger)? = rule["trigger"],
              case .object(let values)? = trigger["futureTrigger"] else { return XCTFail("not kept") }
        XCTAssertEqual(values["min"], .int(Int.min))
        XCTAssertEqual(values["max"], .int(Int.max))
        XCTAssertEqual(values["umax"], .uint(UInt64.max), "not rounded through Double")
        // JSONDecoder does not tell 1.0 from 1: it is written back as 1, the same JSON number.
        XCTAssertEqual(values["one"], .int(1))
        XCTAssertEqual(values["half"], .double(0.5))

        let saved = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertTrue(saved.contains("\(UInt64.max)"), saved)
        XCTAssertTrue(saved.contains("\(Int.min)"), saved)
        XCTAssertEqual(try json(decoded), try json(file([numbers])))
    }

    func testNullBoolAndArrayElementsAreKept() throws {
        let original = file(["null", "true", "[1, \"two\", null]", good(idA, "A")])
        let decoded = try decode(original)
        XCTAssertEqual(decoded.rules.map(\.name), ["A"])
        XCTAssertEqual(decoded.unreadableRules.map(\.position), [0, 1, 2])
        XCTAssertEqual(decoded.unreadableRules.map(\.json), [.null, .bool(true), .array([.int(1), .string("two"), .null])])
        XCTAssertEqual(try json(decoded), try json(original))
    }

    func testANumberNoTypeCanHoldDoesNotBreakTheFile() throws {
        // 1e400 fits no Swift number. The rule is skipped like any other; it cannot be written back, so
        // the status says it is left out on save (the backup before every save keeps it, ADR-0004).
        let huge = #"{"name": "Huge", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"delay": {"seconds": 1e400}}]}"#
        let decoded = try decode(file([good(idA, "A"), huge, futureZone]))
        XCTAssertEqual(decoded.rules.map(\.name), ["A"])
        XCTAssertEqual(decoded.unreadableRules.map(\.name), ["Huge", "Future"])
        XCTAssertNil(decoded.unreadableRules[0].json)
        XCTAssertTrue(decoded.unreadableRules[0].summary.hasPrefix("Rule 2 “Huge”: "), decoded.unreadableRules[0].summary)
        XCTAssertTrue(decoded.unreadableRules[0].reason.hasSuffix("left out when the file is saved"))
        XCTAssertFalse(decoded.unreadableRules[0].summary.contains("1e400"))

        XCTAssertEqual(rulesArray(try json(decoded)).map(name), ["A", "Future"])
        XCTAssertEqual(decoded.unreadableRulesAsSaved.map(\.name), ["Future"])
        XCTAssertEqual(decoded.unreadableRulesAsSaved.map(\.position), [1])
    }

    /// Without the file's text for certain, such a rule is left out as before, and says so (#137).
    func testTheTextOfARuleIsNotGuessed() throws {
        let huge = #"{"name": "Huge", "x": 1e999}"#
        for (text, told) in [(file([huge]), true), (file([huge], extra: #""rules": [], "#), false)] {
            let decoder = JSONDecoder()
            decoder.userInfo[.ruleFileSource] = Data(text.utf8)
            // Whichever of two "rules" keys Foundation reads.
            for kept in try decoder.decode(RuleFile.self, from: Data(text.utf8)).unreadableRules {
                XCTAssertEqual(kept.text, told ? huge : nil, text)
                XCTAssertEqual(kept.reason.contains("left out"), !told, kept.reason)
            }
        }
        XCTAssertNil(RuleElementTexts.read(Data(file([huge]).utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })))
    }

    /// A text is written only by `fileData`: a plain encoder fails rather than leave the rule out.
    func testAKeptTextIsNeverSilentlyDropped() throws {
        let kept = UnreadableRule(position: 0, name: nil, reason: "r", json: nil, text: "1e999")
        let file = RuleFile(profile: "default", rules: [], unreadableRules: [kept])
        XCTAssertThrowsError(try JSONEncoder().encode(file))
        XCTAssertTrue(String(decoding: try file.fileData(using: JSONEncoder()), as: UTF8.self).contains(#""rules":[1e999]"#))
        XCTAssertEqual(file.unreadableRulesAsSaved, [kept])
        XCTAssertEqual(try JSONDecoder().decode(UnreadableRule.self, from: JSONEncoder().encode(kept)), kept)
    }

    /// Thousands of rules kept as text are put back in one pass: searching from the start for each took 45 s for these.
    func testManyKeptTextsAreWrittenQuickly() throws {
        let kept = (0..<20_000).map { UnreadableRule(position: $0, name: nil, reason: "r", json: nil, text: "[\($0), 1e999]") }
        let file = RuleFile(profile: "default", rules: [], unreadableRules: kept)
        let start = Date()
        let data = try file.fileData(using: JSONEncoder())
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertEqual(RuleElementTexts.read(data), kept.compactMap(\.text))
    }

    // MARK: - Whole-file failures stay as they were (ADR-0004)

    func testAFileWithoutUsableStructureStillFailsAsAWhole() {
        for text in [
            "{ not json",
            #"[{"name": "A"}]"#,
            #"{"rules": {"name": "A"}}"#,
            #"{"rules": "none"}"#,
            #"{"profile": 5, "rules": []}"#
        ] {
            XCTAssertThrowsError(try decode(text), text)
        }
    }

    func testMissingOrNullRulesStillMeanNoRules() throws {
        XCTAssertEqual(try decode(#"{"profile": "work"}"#), RuleFile(profile: "work", rules: []))
        XCTAssertEqual(try decode(#"{"profile": "work", "rules": null}"#), RuleFile(profile: "work", rules: []))
    }

    // MARK: - Saving back

    func testSavingWithoutEditsWritesTheSameRulesInTheSameOrder() throws {
        let original = file([good(idA, "A"), futureZone, good(idB, "B"), "42"])
        let decoded = try decode(original)
        XCTAssertEqual(try json(decoded), try json(original))
    }

    func testSavingTwiceIsStable() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var first = try decode(file([futureZone, good(idA, "A"), futureZone]))
        first.rules.append(Rule(name: "New", trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp]))
        let once = try encoder.encode(first)
        let reread = try JSONDecoder().decode(RuleFile.self, from: once)
        XCTAssertEqual(reread.unreadableRules.map(\.position), [0, 2])
        XCTAssertEqual(reread.rules.map(\.name), ["A", "New"])
        XCTAssertEqual(try encoder.encode(reread), once, "the second save writes the same bytes")
    }

    func testDeletingAddingAndReorderingKeepsTheUnreadableRule() throws {
        var decoded = try decode(file([good(idA, "A"), futureZone, good(idB, "B"), good(idC, "C")]))

        // Delete the rule before it: it moves up by one only if its index is past the end.
        decoded.rules.removeAll { $0.name == "A" }
        XCTAssertEqual(rulesArray(try json(decoded)).map(name), ["B", "Future", "C"])

        // Add one at the end.
        decoded.rules.append(Rule(name: "D", trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp]))
        XCTAssertEqual(rulesArray(try json(decoded)).map(name), ["B", "Future", "C", "D"])

        // Reorder.
        decoded.rules.reverse()
        XCTAssertEqual(rulesArray(try json(decoded)).map(name), ["D", "Future", "C", "B"])

        // Delete all readable rules: the unreadable one is still saved.
        decoded.rules = []
        XCTAssertEqual(rulesArray(try json(decoded)), [try json(futureZone)])
    }

    func testUnreadableRulesKeepTheirOrderAtTheSameIndex() throws {
        // Several land past the end of a shorter list: each goes after the one before it.
        var decoded = try decode(file([good(idA, "A"), good(idB, "B"), good(idC, "C"), "1", "2", "3"]))
        decoded.rules = []
        XCTAssertEqual(rulesArray(try json(decoded)), [.int(1), .int(2), .int(3)])
        XCTAssertEqual(decoded.unreadableRulesAsSaved.map(\.position), [0, 1, 2])

        // Equal positions, given in any order: kept in the order of `unreadableRules`.
        let a = try decode(file([good(idA, "A"), good(idB, "B")])).rules
        let same = RuleFile(profile: "default", rules: a, unreadableRules: [
            UnreadableRule(position: 1, name: nil, reason: "r", json: .string("x")),
            UnreadableRule(position: 5, name: nil, reason: "r", json: .string("z")),
            UnreadableRule(position: 1, name: nil, reason: "r", json: .string("y"))
        ])
        XCTAssertEqual(rulesArray(try json(same)).map { name($0) ?? ($0 == .string("x") ? "x" : $0 == .string("y") ? "y" : "z") },
                       ["A", "x", "y", "B", "z"])
        XCTAssertEqual(same.unreadableRulesAsSaved.map(\.position), [1, 2, 4])
    }

    func testPositionsAsSavedFollowEdits() throws {
        var decoded = try decode(file([good(idA, "A"), good(idB, "B"), futureZone, good(idC, "C")]))
        XCTAssertEqual(decoded.unreadableRulesAsSaved.map(\.position), [2], "unchanged without edits")
        decoded.rules.removeAll { $0.name != "C" }
        XCTAssertEqual(rulesArray(try json(decoded)).map(name), ["C", "Future"])
        let asSaved = decoded.unreadableRulesAsSaved
        XCTAssertEqual(asSaved.map(\.position), [1])
        XCTAssertEqual(asSaved.map(\.summary), ["Rule 2 “Future”: trigger.trackpadTap.zone: unknown or invalid value"])
        // What the saved file reads back as.
        let reread = try JSONDecoder().decode(RuleFile.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(reread.unreadableRules, asSaved)
    }

    func testDuplicateIDsAreKeptAsTheyWere() throws {
        // The unreadable rule shares an id with a readable one. Neither replaces the other.
        let twin = futureZone.replacingOccurrences(of: "00000000-0000-0000-0000-0000000000FF", with: idA)
        var decoded = try decode(file([good(idA, "A"), twin]))
        XCTAssertEqual(decoded.rules.map(\.name), ["A"])
        XCTAssertEqual(decoded.unreadableRules.count, 1)
        decoded.rules[0].enabled = false
        let saved = rulesArray(try json(decoded))
        XCTAssertEqual(saved.map(name), ["A", "Future"])
        XCTAssertEqual(saved[1], try json(twin))
    }

    func testTheSameRuleIsReadOnceItBecomesReadable() throws {
        // Stand-in for an app update that understands the rule: the saved JSON is the original, so the
        // version that understands it reads the same rule, with the same id, exactly once.
        let missingTrigger = #"{"id": "\#(idC)", "name": "Later", "actions": [{"hideFrontApp": {}}]}"#
        var decoded = try decode(file([good(idA, "A"), missingTrigger]))
        decoded.rules.append(Rule(name: "New", trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp]))
        var saved = try json(decoded)
        guard case .object(var top) = saved, case .array(var rules)? = top["rules"],
              case .object(var later) = rules[1] else { return XCTFail("unexpected shape") }
        XCTAssertEqual(rules[1], try json(missingTrigger))
        later["trigger"] = try json(#"{"trackpadTap": {"fingers": 3}}"#)
        rules[1] = .object(later)
        top["rules"] = .array(rules)
        saved = .object(top)

        let updated = try JSONDecoder().decode(RuleFile.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(updated.unreadableRules, [])
        XCTAssertEqual(updated.rules.map(\.name), ["A", "Later", "New"])
        XCTAssertEqual(updated.rules[1].id.uuidString, idC)
    }

    func testRawJSONRoundTripsEveryKindOfValue() throws {
        let text = #"{"a": 1, "b": true, "c": 1.5, "d": null, "e": "x", "f": [0, false, {"g": -2}], "h": {}}"#
        let value = try json(text)
        XCTAssertEqual(value, .object([
            "a": .int(1), "b": .bool(true), "c": .double(1.5), "d": .null, "e": .string("x"),
            "f": .array([.int(0), .bool(false), .object(["g": .int(-2)])]), "h": .object([:])
        ]))
        XCTAssertEqual(try JSONDecoder().decode(RawJSON.self, from: JSONEncoder().encode(value)), value)
    }

    func testDefaultRulesHaveNothingUnreadable() {
        XCTAssertEqual(RuleFile.defaultRules.unreadableRules, [])
    }
}
