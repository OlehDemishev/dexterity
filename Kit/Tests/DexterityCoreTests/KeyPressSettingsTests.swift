import XCTest
@testable import DexterityCore

/// The triggers of double presses and keys together and the settings of tap-hold keys (#106, ADR-0051): spelling, files that are
/// read leniently, problems, and what gets armed (only what a rule or a setting asks for).
final class KeyPressSettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> Trigger {
        try JSONDecoder().decode(Trigger.self, from: Data(json.utf8))
    }

    // MARK: Triggers

    func testAChordIsTheSameWhicheverOrderAndCase() throws {
        XCTAssertEqual(Trigger.chord("k", "J"), Trigger.chord("j", "k"))
        XCTAssertEqual(try decode(#"{"keyChord":{"keys":["K","j"]}}"#).canonical, Trigger.chord("j", "k"))
        XCTAssertEqual(Trigger.chord("j", "k").chordCodes?.0, 38)
        XCTAssertEqual(Trigger.chord("j", "k").chordCodes?.1, 40)
    }

    func testADoublePressOfAModifierIsSpelledWithTheLongName() throws {
        XCTAssertEqual(Trigger.doublePress("cmd"), .keyDoublePress(key: "command"))
        XCTAssertEqual(Trigger.doublePress("Shift"), .keyDoublePress(key: "shift"))
        XCTAssertEqual(try decode(#"{"keyDoublePress":{"key":"Ctrl"}}"#).canonical, .keyDoublePress(key: "control"))
        XCTAssertEqual(Trigger.doublePress("command").doublePressKey, .modifier(.cmd))
        XCTAssertEqual(Trigger.doublePress("escape").doublePressKey, .key(53))
    }

    func testTheJSONRoundTrips() throws {
        for trigger in [Trigger.chord("j", "k"), Trigger.doublePress("command"), Trigger.doublePress("space")] {
            let data = try JSONEncoder().encode(trigger)
            XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: data), trigger)
        }
        XCTAssertEqual(try decode(#"{"keyChord":{"keys":["j","k"]}}"#), .keyChord(keys: ["j", "k"]))
    }

    func testKeysThatCannotBeUsedAreKeptButNeverRun() throws {
        let bad: [Trigger] = [
            .keyChord(keys: ["j"]), .keyChord(keys: ["j", "j"]), .keyChord(keys: ["j", "k", "l"]), .keyChord(keys: ["j", "nosuchkey"]),
            // A modifier is no key of a chord; Caps Lock has no down and up of its own.
            .keyChord(keys: ["j", "capslock"]), .keyDoublePress(key: "nosuchkey"), .keyDoublePress(key: "capslock"),
            .keyDoublePress(key: "keycode:56")
        ]
        for trigger in bad {
            XCTAssertFalse(trigger.hasUsableKeys, "\(trigger)")
            let rule = Rule(name: "x", trigger: trigger, actions: [.hideFrontApp])
            XCTAssertFalse(rule.isWellFormed)
            XCTAssertEqual(RuleIndex(rules: [rule], excludedApps: []).activeTriggers, [], "it arms nothing")
            XCTAssertFalse(trigger.title.isEmpty)
        }
        XCTAssertTrue(Trigger.chord("j", "k").hasUsableKeys)
        XCTAssertTrue(Trigger.doublePress("command").hasUsableKeys)
        XCTAssertTrue(Trigger.doublePress("keycode:105").hasUsableKeys)
    }

    func testTheRuleIndexFindsARuleByTheCanonicalTrigger() throws {
        let rule = Rule(name: "x", trigger: .keyChord(keys: ["K", "j"]), actions: [.hideFrontApp])
        let index = RuleIndex(rules: [rule], excludedApps: [])
        XCTAssertEqual(index.match(.chord("j", "k"), frontBundleID: nil)?.name, "x")
        XCTAssertEqual(index.activeTriggers(forModule: "keyboard"), [.chord("j", "k")])
    }

    func testTheFingerprintIsTheSameForEverySpelling() {
        let a = Rule(name: "x", trigger: .keyChord(keys: ["K", "j"]), actions: [.hideFrontApp])
        let b = Rule(id: a.id, name: "x", trigger: .chord("j", "k"), actions: [.hideFrontApp])
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        let c = Rule(id: a.id, name: "x", trigger: .chord("j", "l"), actions: [.hideFrontApp])
        XCTAssertNotEqual(a.fingerprint, c.fingerprint)
    }

    func testTitlesAreWholeTexts() {
        for trigger in [Trigger.doublePress("command"), .doublePress("shift"), .doublePress("option"), .doublePress("control"),
                        .doublePress("escape"), .chord("j", "k")] {
            XCTAssertFalse(trigger.title.isEmpty)
            XCTAssertEqual(TriggerCatalog.group(of: trigger), .keyboard)
            XCTAssertFalse(TriggerCatalog.symbol(for: trigger).isEmpty)
        }
        XCTAssertEqual(Trigger.chord("j", "k").title, "J and K pressed together")
        XCTAssertEqual(Trigger.doublePress("command").title, "Double press of the Command key")
    }

    func testTheEditorOffersThem() {
        let titles = TriggerCatalog.entries.filter { $0.group == .keyboard }.map(\.trigger)
        XCTAssertTrue(titles.contains(.doublePress("command")))
        XCTAssertTrue(titles.contains { $0.chordCodes != nil })
        XCTAssertFalse(TriggerCatalog.search("double").filter { $0.group == .keyboard }.isEmpty)
    }

    // MARK: Settings

    func testNoOptionIsTheDefaultsAndTheDefaultsLeaveNoOption() {
        var settings = ModuleSettings()
        XCTAssertEqual(KeyPressSettings(settings: settings), KeyPressSettings())
        KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])]).write(into: &settings)
        XCTAssertNotNil(settings.options[KeyPressSettings.optionKey])
        KeyPressSettings().write(into: &settings)
        XCTAssertNil(settings.options[KeyPressSettings.optionKey])
    }

    func testSettingsRoundTripThroughTheOption() {
        let asked = KeyPressSettings(tapHold: [TapHoldKey(key: "A", modifiers: [.cmd, .shift]), TapHoldKey(key: "s", modifiers: [.opt], holdTime: 0.35)],
                                     holdTime: 0.25, decision: .onPress, chordWindow: 0.08, doublePressWindow: 0.4)
        var settings = ModuleSettings()
        asked.write(into: &settings)
        XCTAssertEqual(KeyPressSettings(settings: settings), asked)
        XCTAssertEqual(asked.tapHold.first?.key, "a")
    }

    func testBadValuesAreClampedAndBadEntriesSkipped() throws {
        let json = #"{"tapHold":[{"key":"a","modifiers":["cmd"]},{"nonsense":1},{"key":"s","modifiers":["bogus"]},{"key":"a","modifiers":["opt"]}],"holdTime":99,"chordWindow":-1,"doublePressWindow":"x","decision":"sideways"}"#
        let settings = try JSONDecoder().decode(KeyPressSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.holdTime, 1.0)
        XCTAssertEqual(settings.chordWindow, KeyPressSettings.chordWindowRange.lowerBound)
        XCTAssertEqual(settings.doublePressWindow, KeyPressSettings.defaultDoublePressWindow)
        XCTAssertEqual(settings.decision, .onRelease)
        XCTAssertEqual(settings.tapHold.map(\.key), ["a", "s"], "an entry that cannot be read costs no other; a key only once")
        XCTAssertEqual(KeyPressSettings(settings: { var m = ModuleSettings(); m.options["keyPresses"] = "garbage"; return m }()), KeyPressSettings())
    }

    func testAtMostSoManyKeys() {
        let keys = (0..<60).map { TapHoldKey(key: "keycode:\($0)", modifiers: [.cmd]) }
        XCTAssertEqual(KeyPressSettings(tapHold: keys).tapHold.count, KeyPressSettings.maxKeys)
    }

    func testProblemsAreSaidAndTheKeysStayOff() {
        let settings = KeyPressSettings(tapHold: [
            TapHoldKey(key: "a", modifiers: [.cmd]), TapHoldKey(key: "nosuchkey", modifiers: [.cmd]),
            TapHoldKey(key: "shift", modifiers: [.cmd]), TapHoldKey(key: "capslock", modifiers: [.cmd]),
            TapHoldKey(key: "s", modifiers: []), TapHoldKey(key: "d", modifiers: [.cmd]), TapHoldKey(key: "f", modifiers: [.cmd])])
        let remaps = [KeyRemap(fromUsage: 0x07, toUsage: 0x29)]   // D
        let problems = settings.problems(remaps: remaps, holders: [3])   // F is Hyper's
        XCTAssertEqual(problems.map(\.reason), [.unknownKey, .notOrdinaryKey, .notOrdinaryKey, .noModifiers, .keyRemapped, .usedByHyperOrSuper])
        XCTAssertEqual(settings.effective(remaps: remaps, holders: [3]).tapHold.map(\.key), ["a"])
        XCTAssertTrue(problems.allSatisfy { !$0.message.isEmpty })
    }

    // MARK: Arming

    func testWithNoRuleAndNoKeyNothingIsArmed() {
        let settings = KeyPressSettings()
        XCTAssertTrue(settings.recognizers(triggers: []).isEmpty)
        XCTAssertTrue(settings.watchers(triggers: []).isEmpty)
        // A rule that is no key press arms nothing here either.
        XCTAssertTrue(settings.recognizers(triggers: [.trackpadTap(fingers: 2), .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd]))]).isEmpty)
    }

    func testOnlyRulesThatExistArmRecognizersInADeliberateOrder() {
        let settings = KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd]), TapHoldKey(key: "s", modifiers: [.opt])])
        let triggers: Set<Trigger> = [.doublePress("escape"), .chord("k", "j"), .chord("a", "s"), .doublePress("command"), .doublePress("tab")]
        let armed = settings.recognizers(triggers: triggers)
        XCTAssertEqual(armed.map(\.id), ["chord-0-1-50", "chord-38-40-50", "double-press-48-300", "double-press-53-300",
                                          "tap-hold-0-8-200-r", "tap-hold-1-2-200-r"],
                       "keys together, then double presses, then tap-hold keys; each by key code")
        XCTAssertEqual(settings.watchers(triggers: triggers).map(\.modifier), [.cmd], "a modifier is watched, never held back")
        XCTAssertEqual(armed.compactMap(\.trigger).count, 4)
    }

    func testTheIdsChangeWithTheTimes() {
        let triggers: Set<Trigger> = [.chord("j", "k"), .doublePress("escape"), .doublePress("shift")]
        let a = KeyPressSettings(), b = KeyPressSettings(chordWindow: 0.1, doublePressWindow: 0.4)
        XCTAssertNotEqual(a.recognizers(triggers: triggers).map(\.id), b.recognizers(triggers: triggers).map(\.id))
        XCTAssertNotEqual(a.watchers(triggers: triggers).map(\.id), b.watchers(triggers: triggers).map(\.id))
    }

    func testAHoldTimeOfItsOwnBeatsTheDefault() {
        let settings = KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd], holdTime: 0.4), TapHoldKey(key: "s", modifiers: [.cmd])], holdTime: 0.25)
        let armed = settings.recognizers(triggers: []).compactMap { $0 as? TapHoldRecognizer }
        XCTAssertEqual(armed.map(\.holdTime), [0.4, 0.25])
    }

    func testNoKeyPressFileNamesTypedText() throws {
        // Privacy (ADR-0015): the sources of these recognizers never log or store keys.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DexterityCore/Keyboard")
        for name in ["KeyPresses.swift", "TapHold.swift", "KeyPressSettings.swift", "KeyPressTriggers.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(text.contains("dexLog"), name)
            XCTAssertFalse(text.contains("NSLog"), name)
            XCTAssertFalse(text.contains("print("), name)
        }
    }
}
