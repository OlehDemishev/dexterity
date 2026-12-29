import XCTest
import DexterityCore
@testable import DexterityEngine

/// `listShortcuts` (#113) with fake preferences. Never reads the real Mac's settings.
final class ShortcutEngineTests: XCTestCase {
    private var harness: EngineHarness!

    override func setUp() {
        super.setUp()
        harness = EngineHarness()
        harness.engine.start()
    }

    override func tearDown() {
        harness.tearDown()
        harness = nil
        super.tearDown()
    }

    private func list() -> [ShortcutRow] {
        guard case .shortcuts(let rows) = harness.engine.execute(.listShortcuts, from: .ui) else {
            XCTFail("listShortcuts did not return shortcuts")
            return []
        }
        return rows
    }

    private func spotlight(_ enabled: Int, code: Int) {
        harness.systemPreferences.domains = [SystemShortcutMap.domain: [SystemShortcutMap.key: .dictionary([
            "64": .dictionary(["enabled": .number(enabled), "value": .dictionary([
                "type": .text("standard"), "parameters": .array([.number(32), .number(code), .number(1_048_576)])])])
        ])]]
    }

    func testRulesAndSystemShortcutsWithTheirConflicts() {
        let rule = Rule(name: "Mine", trigger: .keyboardShortcut(combo: KeyCombo(key: "space", modifiers: [.cmd])),
                        actions: [.hideFrontApp])
        XCTAssertEqual(harness.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        spotlight(1, code: 49)
        var rows = list()
        XCTAssertFalse(rows.first { $0.id == .rule(rule.id) }?.conflicts.isEmpty ?? true)
        XCTAssertFalse(rows.first { $0.id == .system(64) }?.conflicts.isEmpty ?? true)
        // Read again every time: a change in Keyboard settings shows up.
        spotlight(0, code: 49)
        rows = list()
        XCTAssertEqual(rows.first { $0.id == .system(64) }?.isOn, false)
        XCTAssertTrue(rows.allSatisfy(\.conflicts.isEmpty))
        XCTAssertEqual(Set(harness.systemPreferences.reads.filter { $0 == SystemShortcutMap.domain }).count, 1)
    }

    func testWaitingRulesAreListedAndSaidSo() throws {
        let file = RuleFile(profile: "default", rules: [Rule(name: "Outside", trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])),
                                                             actions: [.runShell(command: "true")])])
        try JSONEncoder().encode(file).write(to: harness.store.ruleFileURL("default"), options: .atomic)
        harness.engine.execute(.reloadConfig, from: .ui)
        XCTAssertEqual(list().first { $0.name == "Outside" }?.isWaiting, true)
    }

    func testSnippetsComeWithTheRules() {
        let rule = Rule(name: "Mine", trigger: .typed(";sig"), actions: [.hideFrontApp])
        XCTAssertEqual(harness.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        XCTAssertEqual(harness.engine.execute(.saveSnippet(snippet: Snippet(name: "Signature", abbreviation: ";sig", text: "x"), basedOn: nil),
                                              from: .ui), .ok)
        XCTAssertEqual(list().first { $0.id == .rule(rule.id) }?.conflicts.count, 1)
    }

    func testOnlyTheAppsWindowsMayReadTheList() {
        for transport in [Transport.cli, .url, .http, .mcp] {
            guard case .denied = harness.engine.execute(.listShortcuts, from: transport) else {
                return XCTFail("\(transport) read the shortcuts")
            }
        }
        XCTAssertFalse(harness.systemPreferences.reads.contains(SystemShortcutMap.domain))
    }

    /// The reader's conversion of a property list as `AppleSymbolicHotKeys` has it, and its limits.
    func testTheReaderConvertsDictionariesWithinLimits() {
        let value: [String: Any] = ["64": ["enabled": true, "value": ["type": "standard", "parameters": [32, 49, 1_048_576]]]]
        XCTAssertEqual(SystemPreferencesReader.convert(value as CFPropertyList, nested: true), .dictionary(["64": .dictionary([
            "enabled": .number(1),
            "value": .dictionary(["type": .text("standard"), "parameters": .array([.number(32), .number(49), .number(1_048_576)])])
        ])]))
        XCTAssertEqual(SystemPreferencesReader.convert(value as CFPropertyList), .other, "only the hotkeys are read deeply")
        var deep: Any = 1
        for _ in 0..<50 { deep = [deep] }
        var converted = SystemPreferencesReader.convert(deep as CFPropertyList, nested: true)
        var depth = 0
        while case .array(let items) = converted { converted = items[0]; depth += 1 }
        XCTAssertEqual(depth, SystemPreferencesReader.maxDepth)
        XCTAssertEqual(converted, .other)
        XCTAssertEqual(SystemPreferencesReader.convert(Array(repeating: 1, count: 3000) as CFPropertyList, nested: true), .other)
        XCTAssertEqual(SystemPreferencesReader.convert(String(repeating: "x", count: 1000) as CFPropertyList, nested: true), .other)
        // #129: one budget for the whole tree, not one for each list.
        func count(_ value: PreferenceValue) -> Int {
            switch value {
            case .array(let items): return 1 + items.map(count).reduce(0, +)
            case .dictionary(let table): return 1 + table.values.map(count).reduce(0, +)
            default: return 1
            }
        }
        let shared = Array(repeating: 1, count: 1000)
        let wide = Array(repeating: shared, count: 1000)
        XCTAssertLessThanOrEqual(count(SystemPreferencesReader.convert(wide as CFPropertyList, nested: true)), SystemPreferencesReader.maxValues + 1)
    }
}
