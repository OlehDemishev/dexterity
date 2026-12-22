import XCTest
@testable import DexterityCore

/// F13 to F20 got names for leader sequences (#107), but a rules file written before that names them `keycode:105` etc., and an
/// approval is a fingerprint of that name: both must go on working. The file below was written by main's encoder and the fingerprints
/// were computed by main's own fingerprint code on it (a scratch test in a worktree of origin/main), not by reading.
final class FunctionKeyNamesTests: XCTestCase {
    private let file = #"""
[{"id":"00000000-0000-4000-8000-000000000001","name":"R","actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"trigger":{"keyboardShortcut":{"combo":{"modifiers":["cmd"],"key":"keycode:105"}}},"enabled":true},{"id":"00000000-0000-4000-8000-000000000001","name":"R","actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"trigger":{"keyDoublePress":{"key":"keycode:105"}},"enabled":true},{"id":"00000000-0000-4000-8000-000000000001","name":"R","actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"trigger":{"keyChord":{"keys":["keycode:105","keycode:107"]}},"enabled":true},{"id":"00000000-0000-4000-8000-000000000001","name":"R","actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"trigger":{"keyboardShortcut":{"combo":{"modifiers":[],"key":"keycode:79"}}},"enabled":true}]
"""#
    private let mainFingerprints = [
        "v1:6e94a9b351f54a2ea6a1380944b1dc17114de05a61ad44de751d050c22f81487",
        "v1:66a9e33a59a80aec1fc165e2ab46078947e48b61a6ec1ee5e0ff2941e5e59a4d",
        "v1:c3360c5b76c0ebf80d78d28c90429f7826c6ef6d28aaa051a7308b27ac7af8bb",
        "v1:4d64ccc1120556aa921d7cdcbef6d36131c28359c005350559f02cab37dcf605"
    ]

    func testARulesFileFromMainStillHasTheSameFingerprints() throws {
        let rules = try JSONDecoder().decode([Rule].self, from: Data(file.utf8))
        XCTAssertEqual(rules.map(\.fingerprint.value), mainFingerprints)
    }

    func testTheSavedAndCanonicalNameStaysKeycodeAndTheKeyStillMatches() throws {
        XCTAssertEqual(KeyCodes.name(for: 105), "keycode:105")
        XCTAssertEqual(KeyCodes.code(for: "keycode:105"), 105)
        let rules = try JSONDecoder().decode([Rule].self, from: Data(file.utf8))
        guard case .keyboardShortcut(let combo) = rules[0].trigger.canonical else { return XCTFail() }
        // What the key tap builds for a press of the key: the name of its code.
        XCTAssertEqual(KeyCombo(key: KeyCodes.name(for: 105), modifiers: [.cmd]), combo)
        let index = RuleIndex(rules: Array(rules.prefix(1)), excludedApps: [])
        XCTAssertFalse(index.activeTriggers.isEmpty)
        XCTAssertTrue(index.activeTriggers.contains(rules[0].trigger.matchKey))
    }

    func testF13InADoublePressOrChordMeansTheSameKey() {
        for number in 13...20 {
            let code = KeyCodes.code(for: "f\(number)")
            XCTAssertNotNil(code)
            XCTAssertEqual(KeyCodes.name(for: code!), "keycode:\(code!)")
            XCTAssertEqual(KeyCodes.displayName(for: "keycode:\(code!)"), "F\(number)")
        }
        let named = Rule(name: "R", trigger: .doublePress("f13"), actions: [.hideFrontApp])
        let numbered = Rule(name: "R", trigger: .doublePress("keycode:105"), actions: [.hideFrontApp])
        XCTAssertEqual(named.trigger.canonical, numbered.trigger.canonical)
        // (On main these were unusable and never ran: a double press by name is a new rule, approved on its own.)
    }

    /// A shortcut whose file says `f13`: it has the fingerprint main gave it (computed by main's own code at fa9b505 on this very
    /// file: `f13` and `F13` give one value), and it runs for the press of the key, which the key tap names `keycode:105`.
    func testAShortcutOnF13ByNameKeepsMainsFingerprintAndMatchesThePress() throws {
        let mainFingerprint = "v1:3e871d8d46df2a6dc8b2f94ac7ec7cd2e853bf8038ac5b3c5c6be947dbd69a98"
        for spelling in ["f13", "F13"] {
            let template = #"[{"id":"00000000-0000-4000-8000-000000000001","name":"R","actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"trigger":{"keyboardShortcut":{"combo":{"modifiers":["cmd"],"key":"SPELLING"}}},"enabled":true}]"#
            let json = template.replacingOccurrences(of: "SPELLING", with: spelling)
            let rules = try JSONDecoder().decode([Rule].self, from: Data(json.utf8))
            XCTAssertEqual(rules[0].fingerprint.value, mainFingerprint, "\(spelling): the fingerprint main gave it")
            let index = RuleIndex(rules: rules, excludedApps: [])
            // What the key tap asks for when F13 is pressed with Command.
            let pressed = Trigger.keyboardShortcut(combo: KeyCombo(key: KeyCodes.name(for: 105), modifiers: [.cmd]))
            XCTAssertEqual(index.match(pressed, frontBundleID: nil)?.id, rules[0].id, "\(spelling): it runs for the press")
        }
    }

    func testTheOtherSpellingsOfAF13ShortcutDoNotMatchAnotherKey() throws {
        let rule = Rule(name: "R", trigger: .keyboardShortcut(combo: KeyCombo(key: "f13", modifiers: [.cmd])), actions: [.hideFrontApp])
        let index = RuleIndex(rules: [rule], excludedApps: [])
        XCTAssertNil(index.match(.keyboardShortcut(combo: KeyCombo(key: KeyCodes.name(for: 107), modifiers: [.cmd])), frontBundleID: nil))
        XCTAssertNil(index.match(.keyboardShortcut(combo: KeyCombo(key: KeyCodes.name(for: 105), modifiers: [])), frontBundleID: nil))
    }

    func testAShortcutOnF13ReadFromAFileIsTheSameRuleWithTheSameFingerprint() throws {
        // A file of keycode names (what main wrote) is untouched by all this.
        let rules = try JSONDecoder().decode([Rule].self, from: Data(file.utf8))
        XCTAssertEqual(rules.map(\.fingerprint.value), mainFingerprints)
    }

    func testNoFunctionKeyHasANameInTheTablesOfMain() {
        for number in 13...20 { XCTAssertNil(KeyCodes.byName["f\(number)"]) }
    }
}
