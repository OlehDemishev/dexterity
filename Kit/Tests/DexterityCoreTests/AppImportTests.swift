import XCTest
@testable import DexterityCore

/// Exports of other apps, written by hand after their formats (ADR-0072): no real person's settings.
final class AppImportTests: XCTestCase {
    private func read(_ json: String) -> AppImport? {
        AppImport.read(Data(json.utf8), bundleID: { $0 == "/Applications/Safari.app" ? "com.apple.Safari" : nil })
    }

    func testRectangle() throws {
        let found = try XCTUnwrap(read("""
        {"bundleId":"com.knollsoft.Rectangle","version":"90","defaults":{},"shortcuts":{
          "leftHalf":{"keyCode":123,"modifierFlags":786432},
          "firstThird":{"keyCode":2,"modifierFlags":786432},
          "bottomCenterNinth":{"keyCode":3,"modifierFlags":1310720},
          "larger":{"keyCode":24,"modifierFlags":786432}}}
        """))
        XCTAssertEqual(found.source, .rectangle)
        XCTAssertEqual(found.rules.map(\.actions), [
            [.snapToArea(area: GridArea(columns: 3, rows: 3, x: 1, y: 2, width: 1, height: 1))],
            [.snapWindow(position: .leftThird)],
            [.snapWindow(position: .leftHalf)]
        ])
        XCTAssertEqual(found.rules.last?.trigger, .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])))
        XCTAssertEqual(found.skipped, [AppImport.Skipped("larger", .action)])
    }

    func testBetterTouchTool() throws {
        let found = try XCTUnwrap(read("""
        {"BTTPresetContent":[
          {"BTTAppBundleIdentifier":"BT.G","BTTTriggers":[
            {"BTTTriggerClass":"BTTTriggerTypeTouchpadAll","BTTTriggerType":102,
             "BTTActionsToExecute":[{"BTTPredefinedActionType":5}]},
            {"BTTTriggerClass":"BTTTriggerTypeKeyboardShortcut","BTTTriggerType":0,"BTTShortcutKeyCode":49,
             "BTTShortcutModifierKeys":1048576,"BTTEnabled":0,
             "BTTActionsToExecute":[{"BTTPredefinedActionType":49,"BTTLaunchPath":"/Applications/Safari.app"},
                                    {"BTTPredefinedActionType":246,"BTTTerminalCommand":"say hi"}]},
            {"BTTTriggerClass":"BTTTriggerTypeTouchpadAll","BTTTriggerType":104,"BTTTriggerTypeDescription":"3 Finger Tap",
             "BTTActionsToExecute":[{"BTTPredefinedActionType":5},{"BTTPredefinedActionType":999}]},
            {"BTTTriggerClass":"BTTTriggerTypeTouchpadAll","BTTTriggerType":105,"BTTTriggerTypeDescription":"held",
             "BTTRequiredModifierKeys":1048576,"BTTActionsToExecute":[{"BTTPredefinedActionType":5}]}]},
          {"BTTAppBundleIdentifier":"com.apple.Safari","BTTTriggers":[
            {"BTTTriggerClass":"BTTTriggerTypeTouchpadAll","BTTTriggerType":173,
             "BTTActionsToExecute":[{"BTTPredefinedActionType":264,"BTTShortcutToSend":"55,13"}]}]}]}
        """))
        XCTAssertEqual(found.source, .betterTouchTool)
        XCTAssertEqual(found.rules.map(\.trigger), [
            .trackpadSwipe(fingers: 3, direction: .up),
            .keyboardShortcut(combo: KeyCombo(key: "space", modifiers: [.cmd])),
            .trackpadTap(fingers: 2)
        ])
        XCTAssertEqual(found.rules[1].actions, [.openApp(bundleID: "com.apple.Safari"), .runShell(command: "say hi")])
        XCTAssertFalse(found.rules[1].enabled)
        XCTAssertEqual(found.rules[2].actions, [.sendShortcut(combo: KeyCombo(key: "w", modifiers: [.cmd]))])
        XCTAssertEqual(found.rules[2].onlyInApps, ["com.apple.Safari"])
        XCTAssertEqual(found.skipped, [AppImport.Skipped("3 Finger Tap", .action), AppImport.Skipped("held", .condition)])
    }

    func testKarabiner() throws {
        let found = try XCTUnwrap(read("""
        {"profiles":[{"name":"no"},{"selected":true,
          "simple_modifications":[{"from":{"key_code":"caps_lock"},"to":[{"key_code":"left_control"}]}],
          "devices":[{"identifiers":{"vendor_id":1,"product_id":2},
                      "simple_modifications":[{"from":{"key_code":"a"},"to":[{"key_code":"b"}]}]}],
          "complex_modifications":{"rules":[
            {"description":"Terminal","manipulators":[{"type":"basic",
              "from":{"key_code":"h","modifiers":{"mandatory":["right_command"]}},"to":[{"key_code":"left_arrow"}],
              "conditions":[{"type":"frontmost_application_if","bundle_identifiers":["^com\\\\.apple\\\\.Terminal$"]}]}]},
            {"description":"Hyper","manipulators":[{"type":"basic","from":{"key_code":"caps_lock"},
              "to":[{"key_code":"left_shift","modifiers":["left_command","left_control","left_option"]}]}]},
            {"description":"Alone","manipulators":[{"type":"basic","from":{"key_code":"j"},"to":[{"key_code":"k"}],
              "to_if_alone":[{"key_code":"l"}]}]},
            {"description":"Variable","manipulators":[{"type":"basic","from":{"key_code":"j","modifiers":{"mandatory":["command"]}},
              "to":[{"key_code":"k"}],"conditions":[{"type":"variable_if","name":"x","value":1}]}]}]}}]}
        """))
        XCTAssertEqual(found.source, .karabiner)
        XCTAssertEqual(found.remaps.map { [$0.fromUsage, $0.toUsage] }, [[0x39, 0xE0], [0x04, 0x05]])
        XCTAssertEqual(found.remaps.map(\.keyboards), [.all, .device(vendor: 1, product: 2)])
        XCTAssertEqual(found.rules.map(\.trigger), [.keyboardShortcut(combo: KeyCombo(key: "h", modifiers: [.cmd]))])
        XCTAssertEqual(found.rules.first?.actions, [.sendShortcut(combo: KeyCombo(key: "left", modifiers: []))])
        XCTAssertEqual(found.rules.first?.onlyInApps, ["com.apple.Terminal"])
        XCTAssertEqual(found.skipped, [AppImport.Skipped("Hyper", .hyper), AppImport.Skipped("Alone", .action),
                                       AppImport.Skipped("Variable", .condition)])
    }

    func testAnythingElseIsNotAnExport() {
        for text in ["", "[]", "{}", "[1,2]", "{\"shortcuts\":{}}", "not json"] { XCTAssertNil(read(text), text) }
    }
}
