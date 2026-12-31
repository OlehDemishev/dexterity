import XCTest
@testable import DexterityCore

/// Listing and deleting rules that could not be read (#26, ADR-0030, ADR-0033): the identity, the
/// removal, the JSON the window shows, the selection, and the transport policy.
final class UnreadableRuleDeleteTests: XCTestCase {
    private func good(_ name: String) -> String {
        #"{"name": "\#(name)", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]}"#
    }

    /// Unknown action, an unknown key, and numbers that must come back as written: an integer, one above
    /// Int.max, a fraction. No id.
    private func future(_ name: String) -> String {
        #"{"name": "\#(name)", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"teleport": {"to": 7, "big": 18446744073709551615, "f": 0.25}}], "futureKey": {"x": [1, 2.5, null]}}"#
    }

    private func file(_ rules: [String]) -> String {
        #"{"schemaVersion": 1, "profile": "default", "rules": [\#(rules.joined(separator: ", "))]}"#
    }

    private func decode(_ text: String) throws -> RuleFile {
        try JSONDecoder().decode(RuleFile.self, from: Data(text.utf8))
    }

    /// Saves and reads back, as the engine does.
    private func roundTrip(_ ruleFile: RuleFile) throws -> RuleFile {
        try JSONDecoder().decode(RuleFile.self, from: JSONEncoder().encode(ruleFile))
    }

    /// The `rules` array of the encoded file, element by element.
    private func savedElements(_ ruleFile: RuleFile) throws -> [RawJSON] {
        let value = try JSONDecoder().decode(RawJSON.self, from: JSONEncoder().encode(ruleFile))
        guard case .object(let object) = value, case .array(let rules)? = object["rules"] else { return [] }
        return rules
    }

    private func name(_ value: RawJSON) -> String? {
        guard case .object(let object) = value, case .string(let name)? = object["name"] else { return nil }
        return name
    }

    private func raw(_ text: String) throws -> RawJSON {
        try JSONDecoder().decode(RawJSON.self, from: Data(text.utf8))
    }

    // MARK: - Identity

    func testIdentityIsPositionPlusAStableContentHash() throws {
        let decoded = try decode(file([good("A"), future("F")]))
        let id = decoded.unreadableRules[0].id
        XCTAssertEqual(id.position, 1)
        XCTAssertEqual(id.contentHash.count, 64, "SHA-256 in hex")
        // Key order and spacing in the file do not matter; the content does.
        let reordered = #"{"futureKey": {"x": [1, 2.5, null]}, "actions": [{"teleport": {"f": 0.25, "big": 18446744073709551615, "to": 7}}], "trigger": {"trackpadTap": {"fingers": 4}}, "name": "F"}"#
        XCTAssertEqual(UnreadableRule.contentHash(of: try raw(reordered)), id.contentHash)
        XCTAssertNotEqual(UnreadableRule.contentHash(of: try raw(future("G"))), id.contentHash)
        XCTAssertEqual(UnreadableRule.contentHash(of: nil), UnreadableRule.notKeptHash)
        // The same in every process: a fixed value, not Swift's seeded Hasher.
        XCTAssertEqual(UnreadableRule.contentHash(of: .object([:])),
                       "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a")
    }

    // MARK: - Removing

    func testRemovingKeepsEveryOtherRuleInItsPlaceExactly() throws {
        let decoded = try decode(file([good("R0"), future("U1"), good("R2"), future("U3"), good("R4")]))
        let before = try savedElements(decoded)
        var edited = decoded
        XCTAssertTrue(edited.removeUnreadableRule(decoded.unreadableRules[0].id))
        XCTAssertEqual(edited.rules, decoded.rules)
        let after = try savedElements(edited)
        XCTAssertEqual(after.map(name), ["R0", "R2", "U3", "R4"])
        // Everything else is written exactly as before: readable rules as saved, the other unreadable
        // rule with its unknown keys and its numbers (7, 2^64-1, 0.25) as read.
        XCTAssertEqual(after, before.enumerated().filter { $0.offset != 1 }.map(\.element))
        XCTAssertEqual(after[2], try raw(future("U3")))
        // The saved file is a valid rule file that reads back to the same picture.
        let reread = try roundTrip(edited)
        XCTAssertEqual(reread.rules, edited.rules)
        XCTAssertEqual(reread.unreadableRules, edited.unreadableRulesAsSaved)
        XCTAssertEqual(reread.unreadableRules.map(\.position), [2])
        XCTAssertEqual(edited.unreadableRules.map(\.position), [2], "positions follow the file")
    }

    func testDuplicatesAreToldApartByPosition() throws {
        let decoded = try decode(file([future("Twin"), good("R"), future("Twin")]))
        let ids = decoded.unreadableRules.map(\.id)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(ids[0].contentHash, ids[1].contentHash)
        XCTAssertNotEqual(ids[0], ids[1])

        var last = decoded
        XCTAssertTrue(last.removeUnreadableRule(ids[1]))
        XCTAssertEqual(try savedElements(last).map(name), ["Twin", "R"])
        XCTAssertEqual(last.unreadableRules.map(\.position), [0], "the first one stays")

        var first = decoded
        XCTAssertTrue(first.removeUnreadableRule(ids[0]))
        XCTAssertEqual(try savedElements(first).map(name), ["R", "Twin"])
        XCTAssertEqual(first.unreadableRules.map(\.position), [1])
    }

    func testARuleWithoutIdOrWithABrokenIdCanBeDeleted() throws {
        let noID = #"{"trigger": {"pencilSqueeze": {}}, "actions": []}"#
        let brokenID = #"{"id": "not-a-uuid", "name": "B", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": []}"#
        var decoded = try decode(file([noID, good("A"), brokenID]))
        XCTAssertEqual(decoded.unreadableRules.count, 2)
        XCTAssertNil(decoded.unreadableRules[0].name)
        XCTAssertTrue(decoded.removeUnreadableRule(decoded.unreadableRules[1].id))
        XCTAssertTrue(decoded.removeUnreadableRule(decoded.unreadableRules[0].id))
        XCTAssertEqual(try savedElements(decoded).map(name), ["A"])
        XCTAssertEqual(decoded.unreadableRules, [])
    }

    func testAStaleIdentityChangesNothing() throws {
        let decoded = try decode(file([good("A"), future("F")]))
        let id = decoded.unreadableRules[0].id
        for stale in [
            UnreadableRuleID(position: 0, contentHash: id.contentHash),
            UnreadableRuleID(position: 2, contentHash: id.contentHash),
            UnreadableRuleID(position: 1, contentHash: UnreadableRule.contentHash(of: try raw(future("G")))),
            UnreadableRuleID(position: 1, contentHash: UnreadableRule.notKeptHash)
        ] {
            var edited = decoded
            XCTAssertFalse(edited.removeUnreadableRule(stale), "\(stale)")
            XCTAssertEqual(edited, decoded)
        }
    }

    func testTwoDeletesInARow() throws {
        let decoded = try decode(file([future("U0"), future("U1"), good("R")]))
        let ids = decoded.unreadableRules.map(\.id)
        var edited = decoded
        XCTAssertTrue(edited.removeUnreadableRule(ids[0]))
        // The second identity was read before the first delete: U1 has moved up, so it no longer matches.
        XCTAssertFalse(edited.removeUnreadableRule(ids[1]))
        XCTAssertEqual(try savedElements(edited).map(name), ["U1", "R"])
        // Read again, it does.
        XCTAssertEqual(edited.unreadableRules.map(\.id.position), [0])
        XCTAssertTrue(edited.removeUnreadableRule(edited.unreadableRules[0].id))
        XCTAssertEqual(try savedElements(edited).map(name), ["R"])
        // Deleting the same one twice: the second time there is nothing to delete.
        XCTAssertFalse(edited.removeUnreadableRule(ids[0]))
    }

    func testARuleWhoseJSONWasNotKeptCanBeDeleted() throws {
        let huge = #"{"name": "Huge", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"delay": {"seconds": 1e400}}]}"#
        var decoded = try decode(file([huge, future("F"), good("R")]))
        XCTAssertNil(decoded.unreadableRules[0].json)
        XCTAssertEqual(decoded.unreadableRules[0].id.contentHash, UnreadableRule.notKeptHash)
        XCTAssertTrue(decoded.removeUnreadableRule(decoded.unreadableRules[0].id))
        XCTAssertEqual(decoded.unreadableRules.map(\.position), [0])
        XCTAssertEqual(try savedElements(decoded).map(name), ["F", "R"])
    }

    // MARK: - What the window shows

    func testTitleAndJSON() throws {
        let decoded = try decode(file([good("A"), future("F")]))
        let rule = decoded.unreadableRules[0]
        XCTAssertEqual(UnreadableRuleDisplay.title(rule), "Rule 2 “F”")
        let shown = try XCTUnwrap(UnreadableRuleDisplay.json(rule))
        XCTAssertFalse(shown.isCut)
        XCTAssertEqual(try raw(shown.text), rule.json, "the whole rule, as in the file")
        XCTAssertTrue(shown.text.contains("\n"), "pretty-printed")
        XCTAssertTrue(shown.text.contains("18446744073709551615"))

        var unnamed = rule
        unnamed.name = nil
        XCTAssertEqual(UnreadableRuleDisplay.title(unnamed), "Rule 2")
        unnamed.json = nil
        XCTAssertNil(UnreadableRuleDisplay.json(unnamed))
    }

    func testAHugeRuleIsCutAtALine() throws {
        let long = String(repeating: "x", count: 300)
        let items = (0..<2000).map { #""\#(long)-\#($0)""# }.joined(separator: ", ")
        let rule = try decode(file([#"{"name": "Big", "actions": [\#(items)]}"#])).unreadableRules[0]
        let shown = try XCTUnwrap(UnreadableRuleDisplay.json(rule, limit: 10_000))
        XCTAssertTrue(shown.isCut)
        XCTAssertLessThanOrEqual(shown.text.count, 10_000)
        XCTAssertGreaterThan(shown.totalCharacters, 600_000)
        XCTAssertTrue(shown.text.hasSuffix("\","), "ends at the end of a line")
        XCTAssertLessThanOrEqual(try XCTUnwrap(UnreadableRuleDisplay.json(rule)).text.count, UnreadableRuleDisplay.maxJSONCharacters)
    }

    func testTheSelectionFollowsTheRuleOrIsDropped() throws {
        let decoded = try decode(file([future("U0"), good("R"), future("U2")]))
        let ids = decoded.unreadableRules.map(\.id)
        XCTAssertEqual(UnreadableRuleDisplay.follow(ids[1], in: decoded.unreadableRules), ids[1])
        XCTAssertNil(UnreadableRuleDisplay.follow(nil, in: decoded.unreadableRules))

        // A rule above was deleted: the same rule, moved up one place, stays selected.
        var moved = decoded
        moved.rules = []
        moved = try roundTrip(moved)
        XCTAssertEqual(UnreadableRuleDisplay.follow(ids[1], in: moved.unreadableRules), moved.unreadableRules[1].id)
        XCTAssertEqual(moved.unreadableRules[1].position, 1)

        // Fixed on disk (now readable) or deleted: nothing is selected, never another rule.
        let fixed = try decode(file([future("U0"), good("R"), good("U2")]))
        XCTAssertNil(UnreadableRuleDisplay.follow(ids[1], in: fixed.unreadableRules))
        XCTAssertNil(UnreadableRuleDisplay.follow(ids[1], in: []))

        // Moved and now with a twin: which one is meant cannot be told, so neither.
        let twins = try decode(file([future("U2"), future("U2")]))
        XCTAssertNil(UnreadableRuleDisplay.follow(ids[1], in: twins.unreadableRules))

        // Rules whose JSON was not kept all share one hash: never followed by it.
        let huge = #"{"name": "H", "actions": [{"delay": {"seconds": 1e400}}]}"#
        let hugeFile = try decode(file([good("R"), huge]))
        let gone = UnreadableRuleID(position: 0, contentHash: UnreadableRule.notKeptHash)
        XCTAssertNil(UnreadableRuleDisplay.follow(gone, in: hugeFile.unreadableRules))
    }

    func testReasonsInTheListNeverQuoteValuesFromTheFile() throws {
        let secret = #"{"name": "S", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"runShell": {"cmd": "echo SECRET"}}, {"SECRET-ACTION": {}}], "onlyInApps": "SECRET-APP"}"#
        let decoded = try decode(file([secret, #"{"SECRET-KEY": 1}"#, #""SECRET-STRING""#]))
        XCTAssertEqual(decoded.unreadableRules.count, 3)
        for rule in decoded.unreadableRules {
            XCTAssertFalse(rule.reason.contains("SECRET"), rule.reason)
            XCTAssertFalse(UnreadableRuleDisplay.title(rule).contains("SECRET"))
        }
    }

    // MARK: - Commands

    func testUnreadableRulePolicy() {
        let id = UnreadableRuleID(position: 0, contentHash: "abc")
        let list = Command.listUnreadableRules
        let delete = Command.deleteUnreadableRule(id: id)
        XCTAssertEqual(list.risk, .read)
        XCTAssertEqual(delete.risk, .modify)
        for command in [list, delete] {
            XCTAssertTrue(command.isUnreadableRuleAccess)
            XCTAssertFalse(command.isProblemReport)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            XCTAssertEqual(Transport.cli.decision(for: command), .allow)
            XCTAssertEqual(Transport.url.decision(for: command), .deny)
            XCTAssertEqual(Transport.http.decision(for: command), .deny, "the JSON is for the user's eyes")
            XCTAssertEqual(Transport.mcp.decision(for: command), .deny, "over MCP it would leave the Mac")
        }
        XCTAssertEqual(Transport.mcp.decision(for: .listRules), .deny, "nor the rules' text (ADR-0073)")
        XCTAssertEqual(Transport.http.decision(for: .listRules), .deny)
        XCTAssertFalse(Command.listRules.isUnreadableRuleAccess)
        XCTAssertEqual(delete.summary, "Delete rule 1, which could not be read, from the rules file")
    }

    /// From outside: a position that cannot be in a file is refused, not added to (a crash) or shown.
    func testImpossiblePositionsAreRefusedWhenDecoding() throws {
        for position in ["9223372036854775807", "-1"] {
            let json = #"{"position": \#(position), "contentHash": "x"}"#
            XCTAssertThrowsError(try JSONDecoder().decode(UnreadableRuleID.self, from: Data(json.utf8)), position)
        }
        let last = try JSONDecoder().decode(UnreadableRuleID.self, from: Data(#"{"position": 9223372036854775806, "contentHash": "x"}"#.utf8))
        XCTAssertTrue(Command.deleteUnreadableRule(id: last).summary.contains("9223372036854775807"))
    }

    func testTheHashFollowsTheJSON() {
        var rule = UnreadableRule(position: 0, name: nil, reason: "r", json: .string("a"))
        let first = rule
        rule.json = .string("b")
        XCTAssertEqual(rule.contentHash, UnreadableRule.contentHash(of: .string("b")))
        XCTAssertNotEqual(rule, first)
        XCTAssertNotEqual(rule.id, first.id)
        rule.json = nil
        XCTAssertEqual(rule.id.contentHash, UnreadableRule.notKeptHash)
    }

    func testCommandsAndResultRoundTripAsJSON() throws {
        let id = UnreadableRuleID(position: 3, contentHash: "abc")
        for command in [Command.listUnreadableRules, .deleteUnreadableRule(id: id)] {
            let data = try JSONEncoder().encode(command)
            XCTAssertEqual(try JSONDecoder().decode(Command.self, from: data), command)
        }
        let result = CommandResult.unreadableRules([
            UnreadableRule(position: 0, name: "N", reason: "trigger: missing", json: try raw(future("F"))),
            UnreadableRule(position: 1, name: nil, reason: "unknown or invalid value", json: .null),
            UnreadableRule(position: 2, name: nil, reason: "r", json: nil)
        ])
        let data = try JSONEncoder().encode(result)
        XCTAssertEqual(try JSONDecoder().decode(CommandResult.self, from: data), result,
                       "a rule that is JSON null stays null; one not kept stays not kept")
    }
}
