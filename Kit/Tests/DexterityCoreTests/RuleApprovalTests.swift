import XCTest
@testable import DexterityCore

/// ADR-0034 (#38): which rules need an approval, and the fingerprint that is approved.
final class RuleApprovalTests: XCTestCase {
    private let cmdT = KeyCombo(key: "t", modifiers: [.cmd])

    private func rule(
        name: String = "Terminal",
        enabled: Bool = true,
        trigger: Trigger = .trackpadTap(fingers: 4, zone: .upper),
        onlyInApps: [String]? = ["com.apple.Safari", "com.apple.mail"],
        exceptApps: [String]? = nil,
        actions: [Action]? = nil,
        allowExternalRun: Bool = false
    ) -> Rule {
        Rule(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: name, enabled: enabled, trigger: trigger,
            onlyInApps: onlyInApps, exceptApps: exceptApps,
            actions: actions ?? [.runShell(command: "open -a Terminal"), .delay(seconds: 0.25)],
            allowExternalRun: allowExternalRun
        )
    }

    // MARK: Which rules ask

    func testCodeAndKeyPressesNeedApproval() {
        XCTAssertTrue(Action.runShell(command: "ls").needsApproval)
        XCTAssertTrue(Action.runAppleScript(source: "beep").needsApproval)
        XCTAssertTrue(Action.openURL(url: "file:///Applications/Terminal.app").needsApproval)
        XCTAssertTrue(Action.openURL(url: "x-apple.systempreferences:").needsApproval)
        XCTAssertTrue(Action.sendShortcut(combo: cmdT).needsApproval)
    }

    func testEverythingElseRunsWithoutApproval() {
        let harmless: [Action] = [
            .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
            .openApp(bundleID: "com.apple.Terminal"), .openURL(url: "https://example.com"),
            .openURL(url: "mailto:a@example.com"), .snapWindow(position: .leftHalf),
            .system(command: .lockScreen), .showHUD(text: "Hi"), .delay(seconds: 1),
        ]
        for action in harmless { XCTAssertFalse(action.needsApproval, "\(action)") }
        XCTAssertFalse(rule(actions: harmless).needsApproval)
        XCTAssertTrue(rule(actions: harmless + [.sendShortcut(combo: cmdT)]).needsApproval)
    }

    // MARK: The fingerprint

    /// The fixed value: if this fails, every approval users have would be asked again. Change it only
    /// together with `RuleFingerprint.version` and an ADR.
    func testFingerprintIsPinned() {
        XCTAssertEqual(
            String(decoding: RuleFingerprint.canonicalEncoding(of: rule()), as: UTF8.self),
            "14:dexterity-rule1:17:trigger11:trackpadTap1:45:upper10:onlyInApps1:216:com.apple.Safari14:com.apple.mail"
                + "10:exceptApps1:07:actions1:28:runShell16:open -a Terminal5:delay16:3fd000000000000016:allowExternalRun5:false"
        )
        XCTAssertEqual(rule().fingerprint.value, "v1:d47519ccbfd414099fe4c8eb8d4db84014f26564419c9dd9cf0e129bb7a6c0a3")
    }

    /// Same answers as before the switch became exhaustive: code or key presses ask, nothing else does.
    func testNeedsApprovalIsExecutesCodeOrKeyPresses() {
        let all: [Action] = [
            .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
            .sendShortcut(combo: cmdT), .openApp(bundleID: "a"), .openURL(url: "https://a"), .openURL(url: "file:///a"),
            .openURL(url: ""), .runShell(command: "a"), .runAppleScript(source: "a"), .snapWindow(position: .center),
            .system(command: .missionControl), .showHUD(text: "a"), .delay(seconds: 0),
        ]
        for action in all {
            var isShortcut = false
            if case .sendShortcut = action { isShortcut = true }
            XCTAssertEqual(action.needsApproval, action.executesCode || isShortcut, "\(action)")
        }
    }

    /// Not Codable: a synthesized decoder would skip the check in `init?(storedValue:)`.
    func testFingerprintIsNotCodable() {
        XCTAssertFalse((rule().fingerprint as Any) is Decodable)
        XCTAssertFalse((rule().fingerprint as Any) is Encodable)
    }

    func testFormat() {
        let value = rule().fingerprint.value
        XCTAssertTrue(value.hasPrefix("v1:"))
        XCTAssertEqual(value.count, 3 + 64)
        XCTAssertEqual(RuleFingerprint(storedValue: value), rule().fingerprint)
        for bad in ["", "v1:", "v2:" + String(value.dropFirst(3)), value.uppercased(), value + "0", "v1:" + String(repeating: "g", count: 64)] {
            XCTAssertNil(RuleFingerprint(storedValue: bad), bad)
        }
    }

    func testNameOnOffAndIdDoNotChangeIt() {
        var other = rule(name: "Something else", enabled: false)
        other.id = UUID()
        XCTAssertEqual(other.fingerprint, rule().fingerprint)
    }

    func testEveryFieldThatMattersChangesIt() {
        let base = rule().fingerprint
        let variants: [String: Rule] = [
            "fingers": rule(trigger: .trackpadTap(fingers: 3, zone: .upper)),
            "zone": rule(trigger: .trackpadTap(fingers: 4, zone: .lower)),
            "no zone": rule(trigger: .trackpadTap(fingers: 4)),
            "trigger kind": rule(trigger: .trackpadSwipe(fingers: 4, direction: .up)),
            "pinch": rule(trigger: .trackpadPinch(fingers: 4, direction: .inward)),
            "keyboard": rule(trigger: .keyboardShortcut(combo: cmdT)),
            "only in one app less": rule(onlyInApps: ["com.apple.Safari"]),
            "everywhere": rule(onlyInApps: nil),
            "except": rule(exceptApps: ["com.apple.Terminal"]),
            "only moved to except": rule(onlyInApps: nil, exceptApps: ["com.apple.Safari", "com.apple.mail"]),
            "command": rule(actions: [.runShell(command: "open -a Terminal "), .delay(seconds: 0.25)]),
            "shell to AppleScript": rule(actions: [.runAppleScript(source: "open -a Terminal"), .delay(seconds: 0.25)]),
            "delay": rule(actions: [.runShell(command: "open -a Terminal"), .delay(seconds: 0.26)]),
            "order": rule(actions: [.delay(seconds: 0.25), .runShell(command: "open -a Terminal")]),
            "one action less": rule(actions: [.runShell(command: "open -a Terminal")]),
            "one action more": rule(actions: [.runShell(command: "open -a Terminal"), .delay(seconds: 0.25), .quitFrontApp]),
            "allowExternalRun": rule(allowExternalRun: true),
        ]
        var seen: [RuleFingerprint: String] = [base: "base"]
        for (name, variant) in variants.sorted(by: { $0.key < $1.key }) {
            let fp = variant.fingerprint
            XCTAssertNotEqual(fp, base, name)
            if let twin = seen[fp] { XCTFail("\(name) has the fingerprint of \(twin)") }
            seen[fp] = name
        }
    }

    func testEachActionParameterCounts() {
        let pairs: [(Action, Action)] = [
            (.sendShortcut(combo: cmdT), .sendShortcut(combo: KeyCombo(key: "t", modifiers: [.cmd, .shift]))),
            (.sendShortcut(combo: cmdT), .sendShortcut(combo: KeyCombo(key: "n", modifiers: [.cmd]))),
            (.openApp(bundleID: "a"), .openApp(bundleID: "b")),
            (.openURL(url: "file:///a"), .openURL(url: "file:///b")),
            (.runAppleScript(source: "a"), .runAppleScript(source: "b")),
            (.snapWindow(position: .leftHalf), .snapWindow(position: .rightHalf)),
            (.system(command: .lockScreen), .system(command: .sleepDisplay)),
            (.showHUD(text: "a"), .showHUD(text: "b")),
            (.quitFrontApp, .forceQuitFrontApp),
            (.hideFrontApp, .closeFrontWindow),
            (.closeFrontWindow, .minimizeFrontWindow),
            (.openApp(bundleID: "x"), .openURL(url: "x")),
            (.showHUD(text: "ls"), .runShell(command: "ls")),
        ]
        for (a, b) in pairs {
            XCTAssertNotEqual(rule(actions: [a]).fingerprint, rule(actions: [b]).fingerprint, "\(a) vs \(b)")
        }
    }

    /// Length-prefixed values: no text can pass for the boundary between two values.
    func testNoValueCanImitateAnother() {
        XCTAssertNotEqual(rule(onlyInApps: ["a", "b"]).fingerprint, rule(onlyInApps: ["a1:b"]).fingerprint)
        XCTAssertNotEqual(rule(onlyInApps: ["ab"]).fingerprint, rule(onlyInApps: ["a", "b"]).fingerprint)
        XCTAssertNotEqual(
            rule(actions: [.runShell(command: "a"), .runShell(command: "b")]).fingerprint,
            rule(actions: [.runShell(command: "a8:runShell1:b")]).fingerprint
        )
        XCTAssertNotEqual(rule(onlyInApps: ["x"], exceptApps: nil).fingerprint, rule(onlyInApps: nil, exceptApps: ["x"]).fingerprint)
    }

    /// What means the same gives the same fingerprint.
    func testEquivalentFormsAreEqual() {
        XCTAssertEqual(rule(onlyInApps: nil).fingerprint, rule(onlyInApps: []).fingerprint)
        XCTAssertEqual(rule(onlyInApps: ["b", "a", "a"]).fingerprint, rule(onlyInApps: ["a", "b"]).fingerprint)
        XCTAssertEqual(rule(exceptApps: nil).fingerprint, rule(exceptApps: []).fingerprint)
        let messy = KeyCombo(key: "T", modifiers: [.shift, .cmd, .shift])
        let tidy = KeyCombo(key: "t", modifiers: [.cmd, .shift])
        XCTAssertEqual(rule(actions: [.sendShortcut(combo: messy)]).fingerprint, rule(actions: [.sendShortcut(combo: tidy)]).fingerprint)
    }

    func testStableAcrossKeyOrderAndDecodingRoundTrips() throws {
        let a = """
        {"name": "Terminal", "enabled": true, "allowExternalRun": false,
         "trigger": {"trackpadTap": {"fingers": 4, "zone": "upper"}},
         "onlyInApps": ["com.apple.Safari", "com.apple.mail"],
         "actions": [{"runShell": {"command": "open -a Terminal"}}, {"delay": {"seconds": 0.25}}]}
        """
        let b = """
        {"actions": [{"runShell": {"command": "open -a Terminal"}}, {"delay": {"seconds": 2.5e-1}}],
         "onlyInApps": ["com.apple.mail", "com.apple.Safari"],
         "trigger": {"trackpadTap": {"zone": "upper", "fingers": 4}}, "name": "Other name"}
        """
        let ruleA = try JSONDecoder().decode(Rule.self, from: Data(a.utf8))
        let ruleB = try JSONDecoder().decode(Rule.self, from: Data(b.utf8))
        XCTAssertEqual(ruleA.fingerprint, rule().fingerprint)
        XCTAssertEqual(ruleB.fingerprint, rule().fingerprint)

        let encoder = JSONEncoder()
        for start in [ruleA, ruleB, rule(), rule(trigger: .keyboardShortcut(combo: cmdT), actions: [.sendShortcut(combo: cmdT)])] {
            var current = start
            for _ in 0..<3 {
                encoder.outputFormatting = encoder.outputFormatting.contains(.sortedKeys) ? [.prettyPrinted] : [.sortedKeys]
                current = try JSONDecoder().decode(Rule.self, from: encoder.encode(current))
                XCTAssertEqual(current.fingerprint, start.fingerprint)
            }
        }
    }

    // MARK: Approvals

    func testApprovalsAllowOnlyWhatWasApproved() {
        let asks = rule()
        let harmless = rule(actions: [.snapWindow(position: .leftHalf)])
        let approved = RuleApprovals.loaded([asks.fingerprint])
        XCTAssertTrue(approved.allows(asks))
        XCTAssertTrue(approved.allows(harmless))
        XCTAssertFalse(approved.allows(rule(actions: [.runShell(command: "rm -rf ~")])))
        XCTAssertTrue(approved.allows(rule(name: "Renamed", enabled: false)))

        let empty = RuleApprovals.loaded([])
        XCTAssertTrue(empty.isReadable)
        XCTAssertFalse(empty.allows(asks))
        XCTAssertTrue(empty.allows(harmless))
    }

    func testUnreadableIsNotEmptyAndApprovesNothing() {
        let unreadable = RuleApprovals.unreadable(reason: "no keychain")
        XCTAssertFalse(unreadable.isReadable)
        XCTAssertNotEqual(unreadable, .loaded([]))
        XCTAssertFalse(unreadable.allows(rule()))
        XCTAssertFalse(unreadable.contains(rule().fingerprint))
        XCTAssertTrue(unreadable.allows(rule(actions: [.showHUD(text: "Hi")])))
    }
}
