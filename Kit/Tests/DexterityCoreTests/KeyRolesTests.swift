import XCTest
@testable import DexterityCore

/// The reading of a key's role and the plan of writes behind the Keyboard window (#149, ADR-0058).
final class KeyRolesTests: XCTestCase {
    private let rightCommand: UInt32 = 0xE7
    private let caps: UInt32 = 0x39
    private let escape: UInt32 = 0x29
    private let f19: UInt32 = 0x6E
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
        XCTAssertEqual(KeyNames.code(of: f19), HyperKeyChoice.f19Code)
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

    /// A key that works the mouse in a layer (#114) is set up elsewhere: the window never writes over it.
    func testAMouseKeyOfALayerIsSetUpElsewhere() {
        let sources = KeyRoleSources(layers: LayerSettings(layers: [Layer(key: "space", remaps: [
            LayerRemap(from: "a", to: MouseKeyTarget.leftClick.rawValue)])]))
        guard case .elsewhere(.layer, _, _) = reading(letterA, sources) else { return XCTFail("\(reading(letterA, sources))") }
        for choice in [KeyRoleChoice.asUsual, .language, .otherKey(escape), .action([.hideFrontApp])] {
            let plan = KeyRoles.plan(for: letterA, to: choice, in: sources)
            guard case .failure = plan else { return XCTFail("a write was planned over a mouse key: \(plan)") }
        }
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

    func testCapsLockWithALanguageIsARemapToF19AndARule() {
        let sources = KeyRoleSources()
        let plan = steps(caps, .language, sources)
        XCTAssertEqual(plan.count, 2)
        let after = apply(plan.map(\.write), to: sources)
        XCTAssertEqual(after.remaps.map(\.toUsage), [f19])
        XCTAssertEqual(after.rules.first?.trigger, .keyboardShortcut(combo: KeyCombo(key: "keycode:80", modifiers: [])))
        XCTAssertEqual(reading(caps, after), .role(.language))
        // F19 itself says who has it.
        guard case .elsewhere(.usedByCapsLock, _, _) = reading(f19, after) else { return XCTFail("\(reading(f19, after))") }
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
        XCTAssertTrue(KeyRoles.asksFirst(for: rightCommand, to: .asUsual, in: sources))
        XCTAssertTrue(KeyRoles.asksFirst(for: rightCommand, to: .language, in: sources))
        XCTAssertTrue(KeyRoles.asksFirst(for: rightCommand, to: .otherKey(escape), in: sources))
        XCTAssertFalse(KeyRoles.asksFirst(for: rightCommand, to: .action([next]), in: sources))
    }

    func testALanguageRuleIsDeletedWithoutAQuestionOnlyWhenNothingOfTheUsersIsInIt() {
        let made = apply(steps(rightCommand, .language, KeyRoleSources()).map(\.write), to: KeyRoleSources())
        XCTAssertFalse(KeyRoles.asksFirst(for: rightCommand, to: .asUsual, in: made))
        var named = made
        named.rules[0].name = "My language key"
        XCTAssertTrue(KeyRoles.asksFirst(for: rightCommand, to: .asUsual, in: named))
        XCTAssertTrue(KeyRoles.asksFirst(for: rightCommand, to: .otherKey(escape), in: named))
        XCTAssertFalse(KeyRoles.asksFirst(for: rightCommand, to: .action([.hideFrontApp]), in: named))
        var external = made
        external.rules[0].allowExternalRun = true
        XCTAssertTrue(KeyRoles.asksFirst(for: rightCommand, to: .asUsual, in: external))
    }

    func testSwitchingToOneLayoutIsAnActionAndNotTheLanguageRole() {
        let chosen = Action.switchLayout(target: .chosen(id: "com.example.layout.german"))
        let after = apply(steps(rightCommand, .action([chosen]), KeyRoleSources()).map(\.write), to: KeyRoleSources())
        guard case .role(.action(let rule)) = reading(rightCommand, after) else { return XCTFail("\(reading(rightCommand, after))") }
        XCTAssertEqual(rule.actions, [chosen])
    }

    /// From every role to every other one, the steps taken back in the reverse order leave what was there.
    func testEveryPairOfRolesCanBeUndone() {
        let choices: [KeyRoleChoice] = [.asUsual, .language, .otherKey(escape), .otherKey(letterA), .action([.hideFrontApp]),
                                        .action([.quitFrontApp])]
        for usage in [rightCommand, caps, 0x16, 0x3E] {
            for from in choices {
                let start = apply(steps(usage, from, KeyRoleSources()).map(\.write), to: KeyRoleSources())
                for to in choices {
                    let plan = steps(usage, to, start)
                    let after = apply(plan.map(\.write), to: start)
                    for done in 0...plan.count {
                        let writes = plan.prefix(done).map(\.write) + plan.prefix(done).reversed().map(\.undo)
                        let back = apply(writes, to: start)
                        XCTAssertEqual(Set(back.rules.map(\.fingerprint.value)), Set(start.rules.map(\.fingerprint.value)), "\(usage) \(from) → \(to)")
                        XCTAssertEqual(back.rules.count, start.rules.count, "\(usage) \(from) → \(to)")
                        XCTAssertEqual(back.remaps, start.remaps, "\(usage) \(from) → \(to)")
                    }
                    switch reading(usage, after) {
                    case .role(let role):
                        switch (to, role) {
                        case (.asUsual, .asUsual), (.language, .language): break
                        case (.otherKey(let wanted), .otherKey(let got)): XCTAssertEqual(got, wanted)
                        case (.otherKey(let wanted), .asUsual): XCTAssertEqual(wanted, usage)
                        case (.action(let actions), .action(let rule)): XCTAssertEqual(rule.actions, actions)
                        default: XCTFail("\(usage) \(from) → \(to) reads \(role)")
                        }
                    case .elsewhere(let why, _, _): XCTFail("\(usage) \(from) → \(to): \(why)")
                    }
                }
            }
        }
    }

    func testRulesThatCanNoLongerBeReachedAreCounted() {
        let rules = [Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])), actions: [next]),
                     Rule(name: "", trigger: .keySequence(leader: KeyCombo(key: "space", modifiers: [.ctrl]), keys: ["a"]), actions: [next]),
                     Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "s", modifiers: [.cmd])), actions: [next])]
        XCTAssertEqual(KeyRoles.unreachableRules(of: letterA, in: KeyRoleSources(rules: rules)), 2)
        XCTAssertEqual(KeyRoles.unreachableRules(of: rightCommand, in: KeyRoleSources(rules: rules)), 0)
    }

    func testAListOfRemapsTheEngineRefusesOffersNoRoleThatWritesIt() {
        let sources = KeyRoleSources(remaps: [KeyRemap(fromUsage: letterA, toUsage: letterA)])
        for choice: KeyRoleChoice in [.language, .action([.hideFrontApp])] {
            guard case .failure(.remaps(.sameKey)) = KeyRoles.plan(for: caps, to: choice, in: sources) else { return XCTFail("\(choice)") }
        }
        XCTAssertEqual(steps(rightCommand, .language, sources).count, 1, "a role that writes no remap is offered")
    }

    func testCapsLockAndItsRuleAreListedOnce() {
        let after = apply(steps(caps, .language, KeyRoleSources()).map(\.write), to: KeyRoleSources())
        XCTAssertEqual(KeyRoles.changedKeys(in: after).map(\.usage), [caps])
    }

    func testAnActionOverALanguageRuleTakesAwayTheRunFromOutside() {
        var made = apply(steps(rightCommand, .language, KeyRoleSources()).map(\.write), to: KeyRoleSources())
        made.rules[0].allowExternalRun = true
        let after = apply(steps(rightCommand, .action([.hideFrontApp]), made).map(\.write), to: made)
        XCTAssertEqual(after.rules.map(\.actions), [[.hideFrontApp]])
        XCTAssertFalse(after.rules[0].allowExternalRun)
    }

    func testARuleThatWaitsForApprovalLeavesCapsLockRunningNothing() {
        var made = apply(steps(caps, .language, KeyRoleSources()).map(\.write), to: KeyRoleSources())
        XCTAssertFalse(KeyRoles.capsLockDoesNothing(in: made))
        made.waiting = [made.rules[0].id]
        XCTAssertTrue(KeyRoles.capsLockDoesNothing(in: made))
    }

    /// F19 held by a setting and by no rule or remap.
    func testCapsLockNeverTakesF19FromATapHoldKey() {
        let sources = KeyRoleSources(keyPresses: KeyPressSettings(tapHold: [TapHoldKey(key: "keycode:80", modifiers: [.ctrl])]))
        for choice: KeyRoleChoice in [.language, .action([.hideFrontApp])] {
            guard case .failure(.f19Taken) = KeyRoles.plan(for: caps, to: choice, in: sources) else { return XCTFail("\(choice)") }
        }
    }

    func testAFaultInAnotherRemapIsSaidToBeAnotherEntry() {
        XCTAssertTrue(KeyPlanError.remaps(.sameKey).message.contains("Another entry"))
        XCTAssertFalse(KeyPlanError.remaps(.tooMany).message.contains("Another entry"))
    }

    /// Every key of every board, by usage and macOS key code. Written out by hand: a wrong number is a rule for another key.
    func testTheCodeOfEveryKeyOfTheBoard() {
        let table: [UInt32: UInt16] = [
            // a ... z
            0x04: 0, 0x05: 11, 0x06: 8, 0x07: 2, 0x08: 14, 0x09: 3, 0x0A: 5, 0x0B: 4, 0x0C: 34, 0x0D: 38, 0x0E: 40, 0x0F: 37, 0x10: 46,
            0x11: 45, 0x12: 31, 0x13: 35, 0x14: 12, 0x15: 15, 0x16: 1, 0x17: 17, 0x18: 32, 0x19: 9, 0x1A: 13, 0x1B: 7, 0x1C: 16, 0x1D: 6,
            // 1 ... 0
            0x1E: 18, 0x1F: 19, 0x20: 20, 0x21: 21, 0x22: 23, 0x23: 22, 0x24: 26, 0x25: 28, 0x26: 25, 0x27: 29,
            // Return, Escape, Delete, Tab, Space, - = [ ] \ ; ' ` , . /, Caps Lock
            0x28: 36, 0x29: 53, 0x2A: 51, 0x2B: 48, 0x2C: 49, 0x2D: 27, 0x2E: 24, 0x2F: 33, 0x30: 30, 0x31: 42, 0x33: 41, 0x34: 39,
            0x35: 50, 0x36: 43, 0x37: 47, 0x38: 44, 0x39: 57,
            // F1 ... F12
            0x3A: 122, 0x3B: 120, 0x3C: 99, 0x3D: 118, 0x3E: 96, 0x3F: 97, 0x40: 98, 0x41: 100, 0x42: 101, 0x43: 109, 0x44: 103, 0x45: 111,
            // Home, Page Up, Forward Delete, End, Page Down, arrows
            0x4A: 115, 0x4B: 116, 0x4C: 117, 0x4D: 119, 0x4E: 121, 0x4F: 124, 0x50: 123, 0x51: 125, 0x52: 126,
            // The number pad: Clear / * - + Enter 1 ... 9 0 .
            0x53: 71, 0x54: 75, 0x55: 67, 0x56: 78, 0x57: 69, 0x58: 76, 0x59: 83, 0x5A: 84, 0x5B: 85, 0x5C: 86, 0x5D: 87, 0x5E: 88,
            0x5F: 89, 0x60: 91, 0x61: 92, 0x62: 82, 0x63: 65, 0x67: 81,
            // The ISO key (§), F13 ... F19
            0x64: 10, 0x68: 105, 0x69: 107, 0x6A: 113, 0x6B: 106, 0x6C: 64, 0x6D: 79, 0x6E: 80,
            // Left and right Control, Shift, Option, Command
            0xE0: 59, 0xE1: 56, 0xE2: 58, 0xE3: 55, 0xE4: 62, 0xE5: 60, 0xE6: 61, 0xE7: 54
        ]
        var onBoards: Set<UInt32> = []
        for form in KeyboardForm.allCases {
            for full in [false, true] {
                for key in KeyboardBoard.make(form: form, fullSize: full).keys where !key.isFn {
                    onBoards.insert(key.usage)
                    XCTAssertEqual(KeyNames.code(of: key.usage), table[key.usage], "usage \(String(key.usage, radix: 16))")
                }
            }
        }
        XCTAssertEqual(onBoards.subtracting(table.keys), [], "a key of a board without a line in the table")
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
        assertElsewhere(f19, .hyperSuper, KeyRoleSources(hyperSuper: hyper))
        var other = HyperSuperSettings()
        other.super.enabled = true
        assertElsewhere(0x68, .hyperSuper, KeyRoleSources(hyperSuper: other))
        let tapHold = KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.ctrl])])
        assertElsewhere(letterA, .tapHold, KeyRoleSources(keyPresses: tapHold))
        let layers = LayerSettings(layers: [Layer(key: "capslock", tap: .escape, remaps: [LayerRemap(from: "h", to: "left")])])
        assertElsewhere(caps, .layer, KeyRoleSources(layers: layers))
        assertElsewhere(0x0B, .layer, KeyRoleSources(layers: layers))  // H
    }

    func testCapsLockNeverTakesF19FromAnotherUser() {
        let rule = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "f19", modifiers: [])), actions: [.hideFrontApp])
        // Only the roles that need F19 are refused.
        let real = KeyRoleSources(rules: [rule])
        XCTAssertEqual(reading(caps, real), .role(.asUsual))
        for choice: KeyRoleChoice in [.language, .action([.hideFrontApp])] {
            guard case .failure(.f19Taken) = KeyRoles.plan(for: caps, to: choice, in: real) else { return XCTFail("\(choice)") }
        }
        XCTAssertEqual(steps(caps, .otherKey(escape), real).count, 1)
        // Another key remapped to F19 does not change Caps Lock as it is, only what it may become.
        let remapped = KeyRoleSources(remaps: [KeyRemap(fromUsage: letterA, toUsage: f19)])
        guard case .failure(.f19Taken) = KeyRoles.plan(for: caps, to: .language, in: remapped) else { return XCTFail() }
    }

    /// #151: F18 is a key like any other. Caps Lock made F18 by hand, with a rule on F18, stays what the user made.
    func testCapsLockMadeF18ByHandIsAnotherKeyAndItsRuleIsF18s() {
        let f18: UInt32 = 0x6D
        let rule = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "keycode:79", modifiers: [])), actions: [.hideFrontApp])
        let made = KeyRoleSources(rules: [rule], remaps: [KeyRemap(fromUsage: caps, toUsage: f18)])
        XCTAssertEqual(reading(caps, made), .role(.otherKey(f18)))
        XCTAssertFalse(KeyRoles.capsLockDoesNothing(in: made))
        guard case .role(.action) = reading(f18, made) else { return XCTFail("\(reading(f18, made))") }
        XCTAssertEqual(apply(steps(caps, .asUsual, made).map(\.write), to: made).rules, [rule], "F18's rule is not Caps Lock's to remove")
        // A rule or remap on F18 does not keep Caps Lock from switching the language.
        let taken = KeyRoleSources(rules: [rule], remaps: [KeyRemap(fromUsage: letterA, toUsage: f18)])
        XCTAssertEqual(reading(caps, apply(steps(caps, .language, taken).map(\.write), to: taken)), .role(.language))
    }

    private func f19Rule() -> Rule {
        Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "f19", modifiers: [])), actions: [.hideFrontApp])
    }

    private var capsToF19: KeyRemap { KeyRemap(fromUsage: caps, toUsage: f19) }

    /// #129: a rule that now switches the language keeps neither the permission nor the name of what it did before.
    func testARuleThatBecomesALanguageRuleLosesItsNameAndPermission() {
        var rule = Rule(name: "My script", trigger: KeyRoles.trigger(for: rightCommand)!, actions: [.runShell(command: "x")])
        rule.allowExternalRun = true
        let after = apply(steps(rightCommand, .language, KeyRoleSources(rules: [rule])).map(\.write), to: KeyRoleSources(rules: [rule]))
        XCTAssertEqual(after.rules.first?.actions, [next])
        XCTAssertEqual(after.rules.first?.allowExternalRun, false)
        XCTAssertNotEqual(after.rules.first?.name, "My script")
    }

    /// #129: a rule on the Caps Lock key itself never runs while Caps Lock is F19.
    func testARuleOnCapsLockItselfIsNotShownAsWhatCapsLockRuns() {
        for actions in [[next], [.hideFrontApp]] {
            let own = Rule(name: "", trigger: .keyboardShortcut(combo: KeyCombo(key: "capslock", modifiers: [])), actions: actions)
            assertElsewhere(caps, .remapAndRule, KeyRoleSources(rules: [own], remaps: [capsToF19]))
        }
    }

    /// #129: F19 held by a tap-hold key or a layer: Caps Lock is not what a rule on F19 says, and its remap may be working.
    func testCapsLockOnF19WithF19HeldBySettingsIsElsewhere() {
        let tapHold = KeyPressSettings(tapHold: [TapHoldKey(key: "keycode:80", modifiers: [.ctrl])])
        let layer = LayerSettings(layers: [Layer(key: "semicolon", remaps: [LayerRemap(from: "keycode:80", to: "left")])])
        for rules in [[], [f19Rule()]] {
            for sources in [KeyRoleSources(rules: rules, remaps: [capsToF19], keyPresses: tapHold),
                            KeyRoleSources(rules: rules, remaps: [capsToF19], layers: layer)] {
                assertElsewhere(caps, .f19Taken, sources)
                XCTAssertFalse(KeyRoles.capsLockDoesNothing(in: sources))
            }
        }
    }

    /// #129: an F19 that is remapped itself is in use, and its remap is not hidden behind Caps Lock's rule.
    func testAnF19ThatIsRemappedIsNotTakenByCapsLockNorHidden() {
        let away = KeyRemap(fromUsage: f19, toUsage: escape)
        guard case .failure(.f19Taken) = KeyRoles.plan(for: caps, to: .language, in: KeyRoleSources(remaps: [away])) else { return XCTFail() }
        let made = KeyRoleSources(rules: [f19Rule()], remaps: [capsToF19, away])
        assertElsewhere(f19, .remapAndRule, made)
        XCTAssertTrue(KeyRoles.changedKeys(in: made).map(\.usage).contains(f19))
    }

    /// #129: Caps Lock changed for one keyboard does not stand for F19's rule in the list.
    func testF19IsListedWhileCapsLockDoesNotShowItsRule() {
        let one = KeyRemap(fromUsage: caps, toUsage: f19, keyboards: .builtIn)
        let made = KeyRoleSources(rules: [f19Rule()], remaps: [one])
        XCTAssertEqual(KeyRoles.changedKeys(in: made).map(\.usage).sorted(), [caps, f19])
    }

    /// #129: another key is not given F19 while Caps Lock's rule is on it.
    func testNoOtherKeyBecomesF19WhileCapsLockUsesIt() {
        let sources = KeyRoleSources(rules: [f19Rule()], remaps: [capsToF19])
        guard case .failure(.usedByCapsLock) = KeyRoles.plan(for: letterA, to: .otherKey(f19), in: sources) else { return XCTFail() }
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
