import XCTest
@testable import DexterityCore

/// The reading of a key's role and the plan of writes behind the Keyboard window (#149, ADR-0058).
final class KeyRolesTests: XCTestCase {
    private let rightCommand: UInt32 = 0xE7
    private let caps: UInt32 = 0x39
    private let escape: UInt32 = 0x29
    private let f18: UInt32 = 0x6D
    private let letterA: UInt32 = 0x04
    private let next = Action.switchLayout(target: .next)

    private func languageRule(_ usage: UInt32) -> Rule {
        Rule(name: "", trigger: KeyRoles.trigger(for: usage)!, actions: [next])
    }

    private func steps(_ usage: UInt32, _ choice: KeyRoleChoice, _ sources: KeyRoleSources,
                       file: StaticString = #filePath, line: UInt = #line) -> [KeyWriteStep] {
        switch KeyRoles.plan(for: usage, to: choice, in: sources) {
        case .success(let steps): return steps
        case .failure(let error):
            XCTFail("\(error)", file: file, line: line)
            return []
        }
    }

    /// The sources after the writes, as the engine would have them.
    private func apply(_ steps: [KeyWrite], to sources: KeyRoleSources) -> KeyRoleSources {
        var result = sources
        for step in steps {
            switch step {
            case .upsertRule(let rule, _):
                if let index = result.rules.firstIndex(where: { $0.id == rule.id }) { result.rules[index] = rule } else { result.rules.append(rule) }
            case .deleteRule(let id): result.rules.removeAll { $0.id == id }
            case .saveRemaps(let remaps): result.remaps = remaps
            }
        }
        return result
    }

    private func reading(_ usage: UInt32, _ sources: KeyRoleSources) -> KeyReading { KeyRoles.reading(of: usage, in: sources) }

    // MARK: The board

    func testEveryKeyOfEveryBoardHasANameAndACodeAndDoesNotOverlap() {
        for form in KeyboardForm.allCases {
            for full in [false, true] {
                let board = KeyboardBoard.make(form: form, fullSize: full)
                XCTAssertEqual(Set(board.keys.map(\.usage)).count, board.keys.count, "a key twice \(form) \(full)")
                for key in board.keys {
                    XCTAssertFalse(KeyNames.name(of: key.usage).contains("0x"), "\(key.usage)")
                    XCTAssertFalse(KeyNames.legend(of: key.usage).contains("0x"), "\(key.usage)")
                    if !key.isFn { XCTAssertNotNil(KeyNames.code(of: key.usage), "no code for \(key.usage)") }
                    XCTAssertLessThanOrEqual(key.x + key.width, board.width + 0.001)
                    XCTAssertLessThanOrEqual(key.y + key.height, board.height + 0.001)
                }
                for (i, a) in board.keys.enumerated() {
                    for b in board.keys[(i + 1)...] {
                        let apart = a.x + a.width <= b.x + 0.001 || b.x + b.width <= a.x + 0.001
                            || a.y + a.height <= b.y + 0.001 || b.y + b.height <= a.y + 0.001
                        XCTAssertTrue(apart, "\(a.usage) and \(b.usage) overlap (\(form), \(full))")
                    }
                }
            }
        }
    }

    func testTheCodesAreThoseOfTheNamesRulesUse() {
        XCTAssertEqual(KeyNames.code(of: letterA), KeyCodes.byName["a"])
        XCTAssertEqual(KeyNames.code(of: 0x1D), KeyCodes.byName["z"])
        XCTAssertEqual(KeyNames.code(of: 0x1E), KeyCodes.byName["1"])
        XCTAssertEqual(KeyNames.code(of: 0x27), KeyCodes.byName["0"])
        XCTAssertEqual(KeyNames.code(of: 0x45), KeyCodes.byName["f12"])
        XCTAssertEqual(KeyNames.code(of: f18), HyperKeyChoice.f18Code)
        for key in ModifierTapKey.allCases {
            XCTAssertTrue((0xE0...0xE7).contains { KeyNames.modifier(of: $0) == key && KeyNames.code(of: $0) == key.keyCode })
        }
    }

    func testArrowKeysMoveToNeighbors() {
        let board = KeyboardBoard.make(form: .ansi, fullSize: false)
        XCTAssertEqual(board.neighbor(of: letterA, .right), 0x16)  // S
        XCTAssertEqual(board.neighbor(of: letterA, .left), caps)
        XCTAssertEqual(board.neighbor(of: letterA, .up), 0x14)  // Q
        XCTAssertEqual(board.neighbor(of: 0x29, .left), 0x29)
        XCTAssertEqual(board.neighbor(of: 0x52, .down), 0x51)  // up arrow to down arrow
        // Fn is passed over.
        XCTAssertEqual(board.neighbor(of: 0xE0, .left), 0xE0)
    }

    func testNamesAreReadableAndGroupsCoverThePicker() {
        XCTAssertEqual(KeyRemapCatalog.name(of: 0x35), "`")
        XCTAssertEqual(KeyRemapCatalog.name(of: escape), "Escape ⎋")
        XCTAssertEqual(KeyRemapCatalog.name(of: 0xE3), "Left Command ⌘")
        XCTAssertEqual(KeyRemapCatalog.name(of: 0x50), "Left Arrow ←")
        XCTAssertEqual(KeyRemapCatalog.groups().flatMap { $0 }.sorted(), KeyRemapCatalog.keys.sorted())
        XCTAssertEqual(KeyRemapCatalog.groups(including: 0x68).last, [0x68])
        XCTAssertFalse(KeyRemapCatalog.groups(excluding: escape).flatMap { $0 }.contains(escape))
    }

    // MARK: Plans and readings

    func testARightCommandThatSwitchesTheLanguageIsAModifierRule() {
        let sources = KeyRoleSources()
        let plan = steps(rightCommand, .language, sources)
        XCTAssertEqual(plan.count, 1)
        let after = apply(plan.map(\.write), to: sources)
        XCTAssertEqual(after.rules.first?.trigger, .modifierTap(key: .rightCommand))
        XCTAssertEqual(after.rules.first?.actions, [next])
        XCTAssertEqual(reading(rightCommand, after), .role(.language))
        XCTAssertTrue(steps(rightCommand, .language, after).isEmpty)
    }

    func testAnOrdinaryKeyIsAPlainShortcutRule() {
        let after = apply(steps(letterA, .language, KeyRoleSources()).map(\.write), to: KeyRoleSources())
        XCTAssertEqual(after.rules.first?.trigger, .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [])))
        XCTAssertEqual(reading(letterA, after), .role(.language))
    }

    /// The case the owner met (#149): right Command remapped to Escape, then given the language.
    func testRightCommandRemappedToEscapeThenChangedToLanguage() {
        let remap = KeyRemap(fromUsage: rightCommand, toUsage: escape)
        let sources = KeyRoleSources(remaps: [remap])
        XCTAssertEqual(reading(rightCommand, sources), .role(.otherKey(escape)))
        let plan = steps(rightCommand, .language, sources)
        XCTAssertEqual(plan.count, 2)
        let after = apply(plan.map(\.write), to: sources)
        XCTAssertEqual(after.remaps, [])
        XCTAssertEqual(reading(rightCommand, after), .role(.language))
        // Taking the first write back leaves things as before.
        XCTAssertEqual(apply([plan[0].write, plan[0].undo], to: sources), sources)
    }

    func testCapsLockWithALanguageIsARemapToF18AndARule() {
        let sources = KeyRoleSources()
        let plan = steps(caps, .language, sources)
        XCTAssertEqual(plan.count, 2)
        let after = apply(plan.map(\.write), to: sources)
        XCTAssertEqual(after.remaps.map(\.toUsage), [f18])
        XCTAssertEqual(after.rules.first?.trigger, .keyboardShortcut(combo: KeyCombo(key: "keycode:79", modifiers: [])))
        XCTAssertEqual(reading(caps, after), .role(.language))
        // F18 itself says who has it.
        guard case .elsewhere(.usedByCapsLock, _, _) = reading(f18, after) else { return XCTFail("\(reading(f18, after))") }
        // Back to usual removes both.
        XCTAssertEqual(apply(steps(caps, .asUsual, after).map(\.write), to: after), sources)
        // To another key: the remap changes, the rule goes.
        let other = apply(steps(caps, .otherKey(escape), after).map(\.write), to: after)
        XCTAssertEqual(other.rules, [])
        XCTAssertEqual(reading(caps, other), .role(.otherKey(escape)))
        // And from another key back to the language.
        XCTAssertEqual(reading(caps, apply(steps(caps, .language, other).map(\.write), to: other)), .role(.language))
    }

    func testChangingAnActionKeepsTheRuleAndAUsersName() {
        let rule = Rule(name: "My key", trigger: .modifierTap(key: .rightCommand), actions: [.hideFrontApp])
        let sources = KeyRoleSources(rules: [rule])
        XCTAssertEqual(reading(rightCommand, sources), .role(.action(rule)))
        let plan = steps(rightCommand, .action([.quitFrontApp]), sources)
        guard case .upsertRule(let new, let basedOn)? = plan.first?.write else { return XCTFail() }
        XCTAssertEqual(new.id, rule.id)
        XCTAssertEqual(new.name, "My key")
        XCTAssertEqual(basedOn, rule.fingerprint.value)
        XCTAssertTrue(KeyRoles.asksFirst(from: .action(rule), to: .asUsual))
        XCTAssertTrue(KeyRoles.asksFirst(from: .action(rule), to: .language))
        XCTAssertTrue(KeyRoles.asksFirst(from: .action(rule), to: .otherKey(escape)))
        XCTAssertFalse(KeyRoles.asksFirst(from: .action(rule), to: .action([next])))
        XCTAssertFalse(KeyRoles.asksFirst(from: .language, to: .asUsual))
    }

    func testAnActionThenAnotherKeyRemapsFirstAndDeletesLast() {
        let rule = Rule(name: "", trigger: .modifierTap(key: .rightCommand), actions: [.hideFrontApp])
        let sources = KeyRoleSources(rules: [rule])
        let plan = steps(rightCommand, .otherKey(escape), sources)
        guard case .saveRemaps = plan.first?.write, case .deleteRule = plan.last?.write, plan.count == 2 else { return XCTFail("\(plan)") }
    }

    func testASwitchedOffRemapOfTheKeyIsKept() {
        let off = KeyRemap(fromUsage: rightCommand, toUsage: escape, enabled: false)
        let sources = KeyRoleSources(remaps: [off])
        XCTAssertEqual(reading(rightCommand, sources), .role(.asUsual))
        XCTAssertEqual(apply(steps(rightCommand, .otherKey(letterA), sources).map(\.write), to: sources).remaps.first, off)
    }

    // MARK: Set up elsewhere

    private func assertElsewhere(_ usage: UInt32, _ why: KeyElsewhere, _ sources: KeyRoleSources,
                                 file: StaticString = #filePath, line: UInt = #line) {
        guard case .elsewhere(let found, _, _) = reading(usage, sources) else {
            return XCTFail("\(reading(usage, sources))", file: file, line: line)
        }
        XCTAssertEqual(found, why, file: file, line: line)
        // Nothing is ever written for such a key.
        for choice: KeyRoleChoice in [.asUsual, .language, .otherKey(escape), .action([.hideFrontApp])] where usage != escape {
            guard case .failure = KeyRoles.plan(for: usage, to: choice, in: sources) else {
                return XCTFail("a plan for \(choice)", file: file, line: line)
            }
        }
    }

    func testWhatIsSetUpElsewhere() {
        var rule = languageRule(rightCommand)
        rule.enabled = false
        assertElsewhere(rightCommand, .switchedOff, KeyRoleSources(rules: [rule]))
        rule = languageRule(rightCommand)
        rule.onlyInApps = ["com.example.app"]
        assertElsewhere(rightCommand, .limited, KeyRoleSources(rules: [rule]))
        rule = languageRule(rightCommand)
        rule.exceptApps = ["com.example.app"]
        assertElsewhere(rightCommand, .limited, KeyRoleSources(rules: [rule]))
        rule = languageRule(rightCommand)
        rule.conditions = [RuleCondition(variable: "mode")]
        assertElsewhere(rightCommand, .limited, KeyRoleSources(rules: [rule]))
        rule = languageRule(rightCommand)
        assertElsewhere(rightCommand, .waiting, KeyRoleSources(rules: [rule], waiting: [rule.id]))
        assertElsewhere(rightCommand, .severalRules, KeyRoleSources(rules: [rule, languageRule(rightCommand)]))
        assertElsewhere(rightCommand, .otherTrigger,
                        KeyRoleSources(rules: [Rule(name: "", trigger: .doublePress("command"), actions: [next])]))
        assertElsewhere(letterA, .otherTrigger, KeyRoleSources(rules: [Rule(name: "", trigger: .chord("a", "s"), actions: [next])]))
        assertElsewhere(rightCommand, .oneKeyboardRemap,
                        KeyRoleSources(remaps: [KeyRemap(fromUsage: rightCommand, toUsage: escape, keyboards: .builtIn)]))
        assertElsewhere(rightCommand, .severalRemaps, KeyRoleSources(remaps: [
            KeyRemap(fromUsage: rightCommand, toUsage: escape), KeyRemap(fromUsage: rightCommand, toUsage: letterA)]))
        assertElsewhere(rightCommand, .remapAndRule, KeyRoleSources(rules: [languageRule(rightCommand)],
                                                                    remaps: [KeyRemap(fromUsage: rightCommand, toUsage: escape)]))
    }

    func testAShortcutWithModifiersIsNotTheKeysOwnRule() {
        let rule = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])), actions: [next])
        XCTAssertEqual(reading(letterA, KeyRoleSources(rules: [rule])), .role(.asUsual))
    }

    func testAnUnreadableRuleThatNamesTheKeyIsElsewhere() throws {
        let json = #"{"trigger":{"modifierTap":{"key":"right_command"}},"actions":[{"fromTheFuture":{}}]}"#
        let raw = try JSONDecoder().decode(RawJSON.self, from: Data(json.utf8))
        let unreadable = UnreadableRule(position: 0, name: nil, reason: "x", json: raw)
        assertElsewhere(rightCommand, .unreadable, KeyRoleSources(unreadable: [unreadable]))
        XCTAssertEqual(reading(0xE3, KeyRoleSources(unreadable: [unreadable])), .role(.asUsual))
        let shortcut = #"{"trigger":{"conditional":{"trigger":{"keyboardShortcut":{"combo":{"key":"a","modifiers":[]}}},"conditions":[]}}}"#
        let other = UnreadableRule(position: 1, name: nil, reason: "x",
                                   json: try JSONDecoder().decode(RawJSON.self, from: Data(shortcut.utf8)))
        assertElsewhere(letterA, .unreadable, KeyRoleSources(unreadable: [other]))
    }

    func testHyperSuperTapHoldAndLayersKeepTheirKeys() {
        var hyper = HyperSuperSettings()
        hyper.hyper.enabled = true
        assertElsewhere(caps, .hyperSuper, KeyRoleSources(hyperSuper: hyper))
        assertElsewhere(f18, .hyperSuper, KeyRoleSources(hyperSuper: hyper))
        var other = HyperSuperSettings()
        other.super.enabled = true
        assertElsewhere(0x68, .hyperSuper, KeyRoleSources(hyperSuper: other))
        let tapHold = KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.ctrl])])
        assertElsewhere(letterA, .tapHold, KeyRoleSources(keyPresses: tapHold))
        let layers = LayerSettings(layers: [Layer(key: "capslock", tap: .escape, remaps: [LayerRemap(from: "h", to: "left")])])
        assertElsewhere(caps, .layer, KeyRoleSources(layers: layers))
        assertElsewhere(0x0B, .layer, KeyRoleSources(layers: layers))  // H
    }

    func testCapsLockNeverTakesF18FromAnotherUser() {
        let rule = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "f18", modifiers: [])), actions: [.hideFrontApp])
        assertElsewhere(caps, .f18Taken, KeyRoleSources(rules: [rule]))
        // Another key remapped to F18 does not change Caps Lock as it is, only what it may become.
        let remapped = KeyRoleSources(remaps: [KeyRemap(fromUsage: letterA, toUsage: f18)])
        guard case .failure(.elsewhere) = KeyRoles.plan(for: caps, to: .language, in: remapped) else { return XCTFail() }
    }

    func testARemapNeverSwitchesOffHyperOrALayer() {
        var hyper = HyperSuperSettings()
        hyper.hyper.enabled = true
        hyper.hyper.key = .f13
        let sources = KeyRoleSources(hyperSuper: hyper)
        XCTAssertFalse(KeyRoles.switchesOff(sources, remaps: [KeyRemap(fromUsage: letterA, toUsage: escape)]))
        XCTAssertTrue(KeyRoles.switchesOff(sources, remaps: [KeyRemap(fromUsage: 0x68, toUsage: escape)]))
        let layers = LayerSettings(layers: [Layer(key: "semicolon", remaps: [LayerRemap(from: "h", to: "left")])])
        XCTAssertTrue(KeyRoles.switchesOff(KeyRoleSources(layers: layers), remaps: [KeyRemap(fromUsage: 0x0B, toUsage: escape)]))
    }

    func testFnCannotBeChosen() {
        guard case .failure(.notPossible) = KeyRoles.plan(for: BoardKey.fnUsage, to: .language, in: KeyRoleSources()) else { return XCTFail() }
    }

    func testChangedKeysAlsoListsKeysNoDrawingShows() {
        let sources = KeyRoleSources(rules: [languageRule(rightCommand)], remaps: [KeyRemap(fromUsage: 0x87, toUsage: escape)])
        XCTAssertEqual(KeyRoles.changedKeys(in: sources).map(\.usage), [rightCommand, 0x87])
    }

    func testTheTriggerListHasTheKeyboardFirst() {
        XCTAssertEqual(TriggerCatalog.Group.allCases.first, .keyboard)
        XCTAssertEqual(TriggerCatalog.entries.first?.group, .keyboard)
    }
}
