import XCTest
import DexterityCore
@testable import DexterityEngine

/// Unreadable rules through the engine (#21): the others work, the status says what was skipped, no
/// transport can run a skipped rule, and rule commands save it back. Fake modules, temp config folder.
final class UnreadableRuleEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")

    /// "Mine" works; "Future" has an unknown action and is allowed to run from links, so only
    /// unreadability keeps every transport away from it.
    private let file = #"""
    {"schemaVersion": 1, "profile": "default", "rules": [
      {"name": "Future", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"quitFrontApp": {}}, {"runShellLater": {"command": "say hi"}}], "allowExternalRun": true},
      {"name": "Mine", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}], "allowExternalRun": true}
    ]}
    """#

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        try? writeText(file, to: h.store.ruleFileURL("default"))
        engine.start()
        engine.frontApp.bundleID.set("test.front")
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private func drainActions() -> [Action] {
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        return h.handler.take().filter { $0 != sentinel }
    }

    private func savedRuleNames() throws -> [String?] {
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: h.store.ruleFileURL("default"))) as? [String: Any]
        return (saved?["rules"] as? [[String: Any]] ?? []).map { $0["name"] as? String }
    }

    func testOtherRulesWorkAndTheStatusNamesTheSkippedOne() {
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Mine"])
        guard case .status(let status) = engine.execute(.getStatus, from: .ui) else { return XCTFail("no status") }
        XCTAssertNil(status.configError)
        XCTAssertEqual(status.unreadableRules, ["Rule 1 “Future”: actions[1]: unknown or invalid value"])
        guard case .rules(let listed) = engine.execute(.listRules, from: .ui) else { return XCTFail("no rules") }
        XCTAssertEqual(listed.map(\.name), ["Mine"])

        XCTAssertEqual(h.trackpad.context?.fire(.trackpadTap(fingers: 3)), true)
        XCTAssertEqual(h.trackpad.context?.fire(.trackpadTap(fingers: 4)), false, "the skipped rule's trigger fires nothing")
        XCTAssertEqual(drainActions(), [.hideFrontApp], "never half of the skipped rule")
    }

    func testNoTransportCanRunAnUnreadableRule() {
        for transport in [Transport.ui, .cli, .url, .http, .mcp] {
            let result = engine.execute(.runRule(name: "Future"), from: transport, confirmed: true)
            XCTAssertNotEqual(result, .ok, transport.rawValue)
        }
        XCTAssertEqual(drainActions(), [])
    }

    func testRuleCommandsSaveTheUnreadableRuleBack() throws {
        let mine = engine.ruleFile.rules[0]
        let added = Rule(name: "Added", trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp])
        XCTAssertEqual(engine.execute(.upsertRule(rule: added), from: .ui), .ok)
        XCTAssertEqual(try savedRuleNames(), ["Future", "Mine", "Added"])

        XCTAssertEqual(engine.execute(.setRuleEnabled(id: mine.id, enabled: false), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.deleteRule(id: mine.id), from: .ui), .ok)
        XCTAssertEqual(try savedRuleNames(), ["Future", "Added"])

        // Reloading from the saved file gives the same picture.
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Added"])
        XCTAssertEqual(engine.status.unreadableRules.count, 1)
        let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: h.store.ruleFileURL("default"))) as? [String: Any]
        let future = (kept?["rules"] as? [[String: Any]])?.first
        XCTAssertEqual((future?["actions"] as? [[String: Any]])?.count, 2, "kept as it was, unknown action included")
        XCTAssertEqual(future?["allowExternalRun"] as? Bool, true)
    }

    func testStatusFollowsTheSavedPositions() throws {
        let later = #"""
        {"rules": [
          {"name": "One", "trigger": {"trackpadTap": {"fingers": 2}}, "actions": [{"hideFrontApp": {}}]},
          {"name": "Two", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]},
          {"name": "Huge", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"delay": {"seconds": 1e400}}]},
          {"name": "Future", "trigger": {"trackpadTap": {"fingers": 4, "zone": "middle"}}, "actions": []}
        ]}
        """#
        try writeText(later, to: h.store.ruleFileURL("default"))
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(engine.status.unreadableRules.count, 2)
        XCTAssertTrue(engine.status.unreadableRules[0].hasPrefix("Rule 3 “Huge”"), engine.status.unreadableRules[0])
        XCTAssertTrue(engine.status.unreadableRules[1].hasPrefix("Rule 4 “Future”"))

        // Deleting the first rule saves the file: "Huge" is written back as its text (#137), both move up.
        let huge = #"{"name": "Huge", "trigger": {"trackpadTap": {"fingers": 4}}, "actions": [{"delay": {"seconds": 1e400}}]}"#
        let one = try XCTUnwrap(engine.ruleFile.rules.first { $0.name == "One" })
        XCTAssertEqual(engine.execute(.deleteRule(id: one.id), from: .ui), .ok)
        XCTAssertTrue(try String(contentsOf: h.store.ruleFileURL("default"), encoding: .utf8).contains(huge))
        guard case .status(let status) = engine.execute(.getStatus, from: .ui) else { return XCTFail("no status") }
        XCTAssertEqual(status.unreadableRules.map { $0.prefix(16) }, ["Rule 2 “Huge”: u", "Rule 3 “Future”:"])

        // Adding a rule appends it after the unreadable ones; the status still matches the file.
        let added = Rule(name: "Added", trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp])
        XCTAssertEqual(engine.execute(.upsertRule(rule: added), from: .ui), .ok)
        XCTAssertTrue(try String(contentsOf: h.store.ruleFileURL("default"), encoding: .utf8).contains(huge))
        XCTAssertEqual(engine.status.unreadableRules.map { $0.prefix(16) }, ["Rule 2 “Huge”: u", "Rule 3 “Future”:"])
        let before = engine.status.unreadableRules
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(engine.status.unreadableRules, before, "what the reloaded file says")
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Two", "Added"])
    }

    func testFixingTheFileMakesTheRuleReadable() throws {
        let fixed = file.replacingOccurrences(of: #", {"runShellLater": {"command": "say hi"}}"#, with: "")
        try writeText(fixed, to: h.store.ruleFileURL("default"))
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["Future", "Mine"])
        XCTAssertEqual(engine.status.unreadableRules, [])
    }
}
