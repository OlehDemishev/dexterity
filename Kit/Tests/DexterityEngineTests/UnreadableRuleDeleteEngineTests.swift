import XCTest
import DexterityCore
@testable import DexterityEngine

/// Listing and deleting rules that could not be read through the engine (#26): the right entry or
/// nothing, also when the file changed on disk meanwhile. Fake modules, temp config folder.
final class UnreadableRuleDeleteEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private var url: URL { h.store.ruleFileURL("default") }

    private let twin = #"{"name": "Twin", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"teleport": {"to": 7, "big": 18446744073709551615, "f": 0.25}}], "futureKey": "kept"}"#
    private let noID = #"{"trigger": {"pencilSqueeze": {"pressure": 3}}, "actions": []}"#
    private let mine = #"{"name": "Mine", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]}"#

    private func file(_ rules: [String]) -> String {
        #"{"schemaVersion": 1, "profile": "default", "rules": [\#(rules.joined(separator: ", "))]}"#
    }

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        try? writeText(file([twin, mine, noID, twin]), to: url)
        engine.start()
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private func listed(from transport: Transport = .ui) -> [UnreadableRule] {
        guard case .unreadableRules(let rules) = engine.execute(.listUnreadableRules, from: transport) else { return [] }
        return rules
    }

    /// The saved `rules` array, element by element.
    private func savedElements() throws -> [RawJSON] {
        let value = try JSONDecoder().decode(RawJSON.self, from: Data(contentsOf: url))
        guard case .object(let object) = value, case .array(let rules)? = object["rules"] else { return [] }
        return rules
    }

    private func raw(_ text: String) throws -> RawJSON {
        try JSONDecoder().decode(RawJSON.self, from: Data(text.utf8))
    }

    private func backups() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: h.store.backupsDirectory.path)) ?? []
        return files.filter { $0.hasPrefix("default-") }
    }

    func testListGivesEachRuleWithItsJSON() throws {
        let rules = listed()
        XCTAssertEqual(rules.map(\.position), [0, 2, 3])
        XCTAssertEqual(rules.map(\.name), ["Twin", nil, "Twin"])
        XCTAssertEqual(rules[0].json, try raw(twin))
        XCTAssertEqual(rules[1].json, try raw(noID))
        XCTAssertEqual(rules.map(\.summary), engine.status.unreadableRules)
    }

    func testDeleteRemovesExactlyThatRuleAndKeepsTheRest() throws {
        let before = try savedElements()
        let backupsBefore = backups().count
        let last = listed()[2]
        XCTAssertEqual(engine.execute(.deleteUnreadableRule(id: last.id), from: .ui), .ok)

        // The other twin, the rule without an id and the readable rule are all still there, exactly.
        let after = try savedElements()
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(after[0], before[0])
        XCTAssertEqual(after[2], before[2])
        XCTAssertEqual(after[0], try raw(twin), "unknown keys and numbers as written")
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Mine"])
        XCTAssertGreaterThan(backups().count, backupsBefore, "a backup is made before the write")

        // The status, the list and a reload of the saved file agree.
        XCTAssertEqual(engine.status.unreadableRules.count, 2)
        XCTAssertEqual(listed().map(\.position), [0, 2])
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(listed().map(\.position), [0, 2])
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Mine"])
    }

    func testTwoDeletesInARow() throws {
        let rules = listed()
        XCTAssertEqual(engine.execute(.deleteUnreadableRule(id: rules[0].id), from: .ui), .ok)
        // Read before the first delete: the rule without an id has moved up, so this no longer matches.
        guard case .failed = engine.execute(.deleteUnreadableRule(id: rules[1].id), from: .ui) else {
            return XCTFail("a stale identity must not delete anything")
        }
        XCTAssertEqual(try savedElements().count, 3)
        // Deleting the same rule again finds nothing either: the twin now at 0 is not "the first one".
        guard case .failed = engine.execute(.deleteUnreadableRule(id: rules[0].id), from: .ui) else {
            return XCTFail("the first twin was deleted already; its twin is at another place")
        }
        // With the list read again it works.
        let fresh = listed()
        XCTAssertEqual(fresh.map(\.position), [1, 2])
        XCTAssertEqual(engine.execute(.deleteUnreadableRule(id: fresh[0].id), from: .ui), .ok)
        let saved = try savedElements()
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved[1], try raw(twin))
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Mine"])
        XCTAssertEqual(listed().map(\.position), [1])
    }

    func testAFileChangedOnDiskMeanwhileDeletesNothing() throws {
        let shown = listed()
        // Someone edits the file; the watcher has not reloaded yet (the test clock stands still, so it
        // counts as quiet). The rule at position 0 is no longer the twin.
        let edited = file([mine, twin, noID])
        try writeText(edited, to: url)
        let result = engine.execute(.deleteUnreadableRule(id: shown[0].id), from: .ui)
        guard case .failed(let message) = result else { return XCTFail("\(result)") }
        XCTAssertTrue(message.contains("changed on disk"), message)
        XCTAssertEqual(try Data(contentsOf: url), Data(edited.utf8), "the outside edit is not overwritten")
        // The engine now shows the file as it is.
        XCTAssertEqual(listed().map(\.position), [1, 2])

        // The same content at the same place, after an edit elsewhere in the file: still refused once,
        // because the user chose from a list that is out of date.
        let again = listed()
        try writeText(file([mine, twin, noID, mine]), to: url)
        guard case .failed = engine.execute(.deleteUnreadableRule(id: again[0].id), from: .ui) else {
            return XCTFail("stale list")
        }
        XCTAssertEqual(engine.execute(.deleteUnreadableRule(id: listed()[0].id), from: .ui), .ok)
        XCTAssertEqual(try savedElements().count, 3)
        XCTAssertEqual(listed().map(\.position), [1])
    }

    func testAFileRemovedOnDiskDeletesNothing() throws {
        let shown = listed()
        try FileManager.default.removeItem(at: url)
        guard case .failed = engine.execute(.deleteUnreadableRule(id: shown[0].id), from: .ui) else {
            return XCTFail("the file is gone")
        }
        XCTAssertEqual(listed(), [], "reloaded: defaults, nothing unreadable")
    }

    /// The folder is read-only: nothing can be saved. The rule stays, in the file and in the list.
    func testAFailedSaveDeletesNothingAndSaysSo() throws {
        let before = try Data(contentsOf: url)
        let shown = listed()
        let folder = url.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        guard case .failed(let message) = engine.execute(.deleteUnreadableRule(id: shown[0].id), from: .ui) else {
            return XCTFail("the file could not be written")
        }
        XCTAssertTrue(message.contains("Could not save"), message)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(listed(), shown)

        // Once saving works again, the same choice deletes exactly that rule.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        XCTAssertEqual(engine.execute(.deleteUnreadableRule(id: shown[0].id), from: .ui), .ok)
        XCTAssertEqual(try savedElements().count, 3)
        XCTAssertEqual(try Array(savedElements().dropFirst()), [try raw(noID), try raw(twin)])
    }

    func testTransports() throws {
        let id = listed()[0].id
        for command in [Command.listUnreadableRules, .deleteUnreadableRule(id: id)] {
            guard case .denied = engine.execute(command, from: .http) else { return XCTFail("http \(command)") }
            guard case .denied = engine.execute(command, from: .url) else { return XCTFail("url \(command)") }
            guard case .needsConfirmation = engine.execute(command, from: .mcp) else { return XCTFail("mcp \(command)") }
        }
        XCTAssertEqual(try savedElements().count, 4, "nothing deleted without a yes")
        XCTAssertEqual(listed(from: .cli).count, 3)
        guard case .unreadableRules(let overMCP) = engine.execute(.listUnreadableRules, from: .mcp, confirmed: true) else {
            return XCTFail("confirmed MCP read")
        }
        XCTAssertEqual(overMCP.count, 3)
        XCTAssertEqual(engine.execute(.deleteUnreadableRule(id: id), from: .mcp, confirmed: true), .ok)
        XCTAssertEqual(try savedElements().count, 3)
    }

    func testFixingTheRuleOnDiskMovesItToTheRules() throws {
        let fixed = file([twin, mine, #"{"name": "Fixed", "trigger": {"trackpadTap": {"fingers": 2}}, "actions": []}"#, twin])
        try writeText(fixed, to: url)
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Mine", "Fixed"])
        XCTAssertEqual(listed().map(\.position), [0, 3])
    }
}
