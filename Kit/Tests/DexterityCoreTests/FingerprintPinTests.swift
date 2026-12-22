import XCTest
@testable import DexterityCore

/// The fingerprints of rules that exist today must never change (ADR-0053 point 7, ADR-0034): a changed one asks the user to
/// approve the rule again. The values below were computed by running the code of main before #108 (commit 8ea4d74) on these rules,
/// by extracting that commit with `git archive` into a scratch folder, not by this branch.
final class FingerprintPinTests: XCTestCase {
    private let rulesJSON = #"""
{"profile":"default","rules":[{"actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000001","name":"r1","trigger":{"trackpadTap":{"fingers":3}}},{"actions":[{"quitFrontApp":{}},{"forceQuitFrontApp":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000002","name":"r2","onlyInApps":["com.apple.Safari","com.apple.Mail"],"trigger":{"trackpadTap":{"fingers":4,"zone":"topLeftCorner"}}},{"actions":[{"sendShortcut":{"combo":{"key":"c","modifiers":["cmd"]}}}],"allowExternalRun":false,"enabled":true,"exceptApps":["com.game"],"id":"00000000-0000-0000-0000-000000000003","name":"r3","trigger":{"trackpadDoubleTap":{"fingers":2,"zone":"upper"}}},{"actions":[{"openApp":{"bundleID":"com.apple.Notes"}},{"openURL":{"url":"https://example.com"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000004","name":"r4","trigger":{"trackpadSwipe":{"direction":"upLeft","fingers":3}}},{"actions":[{"runShell":{"command":"say hi"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000005","name":"r5","trigger":{"trackpadPinch":{"direction":"in","fingers":2}}},{"actions":[{"runAppleScript":{"source":"beep"}}],"allowExternalRun":true,"enabled":true,"id":"00000000-0000-0000-0000-000000000006","name":"r6","trigger":{"keyboardShortcut":{"combo":{"key":"n","modifiers":["ctrl","opt"]}}}},{"actions":[{"adjustLevel":{"level":"brightness"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000007","name":"r7","trigger":{"trackpadEdgeSlide":{"edge":"left"}}},{"actions":[{"middleClick":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000008","name":"r8","suppressClick":true,"trigger":{"trackpadClick":{"fingers":3,"zone":"bottomRightCorner"}}},{"actions":[{"snapWindow":{"position":"leftHalf"}},{"system":{"command":"lockScreen"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000009","name":"r9","trigger":{"trackpadForceClick":{"fingers":1}}},{"actions":[{"showHUD":{"text":"hello"}},{"delay":{"seconds":0.5}},{"minimizeFrontWindow":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000010","name":"r10","trigger":{"trackpadEdgeSwipe":{"edge":"top"}}},{"actions":[{"closeFrontWindow":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000011","name":"r11","trigger":{"trackpadRotate":{"direction":"clockwise","fingers":3}}},{"actions":[{"system":{"command":"missionControl"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000012","name":"r12","trigger":{"trackpadHold":{"fingers":4}}},{"actions":[{"system":{"command":"sleepDisplay"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000013","name":"r13","trigger":{"trackpadTipTap":{"resting":2,"side":"left"}}},{"actions":[{"switchWindows":{"pick":"lift","style":"apps"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000014","name":"r14","trigger":{"trackpadSlide":{"axis":"vertical","fingers":3}}},{"actions":[{"adjustLevel":{"level":"volume"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000015","name":"r15","trigger":{"trackpadTurn":{"fingers":2}}},{"actions":[{"adjustLevel":{"level":"volume"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000016","name":"r16","trigger":{"trackpadSpread":{"fingers":2}}},{"actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000017","name":"r17","trigger":{"trackpadShape":{"fingers":3,"shape":"circle"}}},{"actions":[{"sendShortcut":{"combo":{"key":"space","modifiers":["cmd"]}}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000018","name":"r18","trigger":{"keyDoublePress":{"key":"shift"}}},{"actions":[{"sendShortcut":{"combo":{"key":"escape","modifiers":[]}}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000019","name":"r19","trigger":{"keyChord":{"keys":["j","k"]}}},{"actions":[{"snapWindow":{"position":"rightHalf"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000020","name":"r20","trigger":{"keySequence":{"keys":["w","l"],"leader":{"key":"f13","modifiers":[]}}}},{"actions":[{"openURL":{"url":"file:///Applications/Calculator.app"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000021","name":"r21","trigger":{"keyboardShortcut":{"combo":{"key":"a","modifiers":["shift","cmd","ctrl","opt"]}}}},{"actions":[{"showHUD":{"text":"x:y"}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000022","name":"r22","trigger":{"trackpadShape":{"fingers":1,"modifiers":["ctrl","shift"],"shape":"star"}}}],"schemaVersion":1}
"""#

    private let pinned: [String] = [
        "v1:7637c2894c0fcb50b01f4b227d9a69d35cf6ecbeb34729869ea9bac5d396ca69",
        "v1:5edf30cebd8d3b636d247d567b75b083bc159506b31751664b69ff952b9f2e6d",
        "v1:08382fce69ced4bf26721154eb48a159c9a134c1adeca0e1f6048dd54d3f7c26",
        "v1:5d889ee8c5a5b010d06839cb0d0cfc06c64f5017d98e9fe4beb94030622e61fa",
        "v1:c7a25f88d274b693cec0b6616a2a5aa603ef77a3f2b963871f252c9bf86ab292",
        "v1:52848a9807b5098f9b12e96e362da277ccdc2b59c02143b1783083defa5831f3",
        "v1:f99a0cad44d2ba8ee377ce45b659987abf94461aa94807568a59ce81c1bb078f",
        "v1:f1f506cd6058a5aca9ed40b8f5eeb150e205e0d58ea2887b73e28717ce05f75f",
        "v1:c4291fc75105ddfb560f52059048e2ccc871ec5e4c568c18751ae2caa05448f7",
        "v1:84e39c911b765c9c56ebdbce05bb80b40ab4b96a538aad39becaa96322badc0d",
        "v1:6551969b5b527d1ee8246291b0f1d20a570b96c05b7ec6f180146bddf417ee6b",
        "v1:081779f39e290242a4bf4aad7853a9d93881b62401b18a6e98c845839c89811f",
        "v1:7b955ba9b62e2a51864c76b73db7b2d969644de031e7e5a1855fb8520b1cd6da",
        "v1:1f48698a62012a3d1039afc390e35a33928a9b6a3182dbac2a0c29804e49a744",
        "v1:2087bdcb2c08bf8a3d4975dac7321c246fa6fc0f4b4477e77057ebbbe8c0e380",
        "v1:241380433fd9d2bef3af192c65f0d882e61fb494afa551a65f6a4e320c9b2bb1",
        "v1:5f6971a1bd9c817ffc515474f239d2afc218b301f8e5eeead758d5c0c064a0a4",
        "v1:b69c072c8162b6e6581e31378a2552b5679f5296b878c7d280a9951571711aa5",
        "v1:2f05e84470771ebc9efaf62334f52317518400fcffd36c252b5703bb9a2aecb9",
        "v1:7c0981a7d50dc6bcf5217f11865b5570b4b7816ac272cf7774c8680201c91b4b",
        "v1:c90842bfa462629fbace065ec2e0260048644ea76a71441d94ba54be5b80fdf1",
        "v1:ead878ca1dba4b58750205d0d50a371a58d5f9518b49f5e4163b230277870c19"
    ]

    private let pinnedApprovals: [Bool] = [false, false, true, false, true, true, false, true, false, false, false, false, false, false, false, false, false, true, true, false, true, false]

    /// The ready-made rules of main, in order (names are not part of a fingerprint).
    private let pinnedDefaults: [String] = [
        "v1:c7e71a19d07c793cd94516e4b59e83dc2b52b97ebe035907dbb79d9d025fcf05",
        "v1:614307918cdd8d48e0168dcfe52284f9bc95f85d9b6235a25f0f6669072e5a04",
        "v1:f99a0cad44d2ba8ee377ce45b659987abf94461aa94807568a59ce81c1bb078f",
        "v1:af540b18046c95847a8187da3825efa4612f3108743c05222bfc112be631fb8a",
        "v1:e486f65b42ff8d0e7d5504ca8e7ff95fa870f75733738adc4e04863b23a24ca7",
        "v1:0e49dc6abc14b73aac28796f130948a26b597fe7e63901c1cb89a85f974a4d38",
        "v1:a4475d71dfbaaabc701f0a817bdf85a8ab82fbb115b47795eb8095e26c6e0ecf",
        "v1:ae5e05f34a1c654098e18c828d1aa21eee309b6cd1bc31329cb5965ec7734934",
        "v1:cd8d081cec57ce283a4ae7c27543b8ac453b920437492915cb9c043951f0640f",
        "v1:de5894ae60551f1b4242e4aa985f5639eba7c7717dae57b81920ca2a4ed7cbc9",
        "v1:7f1c010c6b9c13c41d7e73eb60cb9d10a6b669ab1ae4dfb0b121a30730bf1b6a",
        "v1:f96bf48c447b192cc3e021deed6001ff13ad845e04116678e6a95c5f643a4453"
    ]

    func testEveryExistingRuleKeepsItsFingerprint() throws {
        let file = try JSONDecoder().decode(RuleFile.self, from: Data(rulesJSON.utf8))
        XCTAssertEqual(file.unreadableRules, [], "every pinned rule is still readable")
        XCTAssertEqual(file.rules.map(\.fingerprint.value), pinned)
        XCTAssertEqual(file.rules.map(\.needsApproval), pinnedApprovals, "which rules ask for an approval did not change either")
    }

    func testTheReadyMadeRulesKeepTheirFingerprints() {
        XCTAssertEqual(Array(RuleFile.defaultRules.rules.map(\.fingerprint.value).prefix(pinnedDefaults.count)), pinnedDefaults)
    }

    func testARuleWithoutConditionsIsWrittenAsBefore() throws {
        // Written with sorted keys: nothing of this feature appears in a rule that does not use it.
        let rule = Rule(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Plain",
                        trigger: .keyboardShortcut(combo: KeyCombo(key: "n", modifiers: [.ctrl, .opt])), actions: [.hideFrontApp])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = String(decoding: try encoder.encode(rule), as: UTF8.self)
        XCTAssertEqual(text, #"{"actions":[{"hideFrontApp":{}}],"allowExternalRun":false,"enabled":true,"id":"00000000-0000-0000-0000-000000000001","name":"Plain","trigger":{"keyboardShortcut":{"combo":{"key":"n","modifiers":["ctrl","opt"]}}}}"#)
    }
}
