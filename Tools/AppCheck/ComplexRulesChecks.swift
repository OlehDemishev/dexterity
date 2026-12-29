import Foundation
import DexterityCore
import DexterityEngine

/// Complex rules (#108) on the real rule editor and the real AppModel: a key of "Press several keys" recorded while the list changes
/// (from outside, an action removed, a row removed, a row added, both), conditions that survive an edit, a save and a reload, and Pause
/// and "Turn All Off" for variables. Each recorded key must land in the row it was recorded for or nowhere, the notice must stand where the
/// user looks, the next key must not be taken, and nothing recurses (`Harness.finish`).
private let a = KeyCombo(key: "a", modifiers: [])
private let b = KeyCombo(key: "b", modifiers: [])
private let c = KeyCombo(key: "c", modifiers: [])
private let z = KeyCombo(key: "z", modifiers: [.opt])

extension Harness {
    /// A saved rule with the action "Press several keys" holding `combos`.
    func savedKeysRule(_ combos: [KeyCombo]) -> (id: UUID, actionID: UUID) {
        editor.newRule()
        guard let id = editor.selection else { expect(false, "no new draft"); return (UUID(), UUID()) }
        let action = DraftAction(action: .pressKeys(combos: combos))
        editor.update(id) { draft in
            draft.name = "Keys"
            draft.setTrigger(.keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd])))
            draft.actions = [action]
        }
        editor.save(id)
        expect(editor.state(id) == .clean, "the rule did not save (state \(editor.state(id)))")
        return (id, action.id)
    }

    func combos(_ id: UUID) -> [KeyCombo] { editor.binding(id).wrappedValue.actions.first?.action.keyCombos ?? [] }

    /// Starts recording the key at `index` of the action, for the list as it is now.
    func recordKey(_ rule: (id: UUID, actionID: UUID), at index: Int) {
        editor.startRecording(.keyInSequence(ruleID: rule.id, actionID: rule.actionID, index: index, keys: combos(rule.id)))
        expect(editor.recording != nil && engineRecording, "recording did not start")
        resetCommands()
    }

    /// A saved rule with one "Press keys" action per combo, not edited in this session: as one read from the file.
    func savedKeyActionsRule(_ combos: [KeyCombo]) -> UUID {
        let rule = Rule(name: "Keys", trigger: .keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd])),
                        actions: combos.map { .sendShortcut(combo: $0) })
        app.run(.upsertRule(rule: rule, basedOn: nil))
        pump()
        expect(editor.state(rule.id) == .clean, "the rule did not save (state \(editor.state(rule.id)))")
        return rule.id
    }

    func pressKeys(_ id: UUID) -> [KeyCombo] { editor.binding(id).wrappedValue.actions.compactMap { $0.action.keyCombo } }

    func recordPressKeys(_ id: UUID, action index: Int) {
        let actionID = editor.binding(id).wrappedValue.actions[index].id
        editor.startRecording(.keys(ruleID: id, actionID: actionID))
        expect(editor.recording != nil && engineRecording, "recording did not start")
        resetCommands()
    }

    /// The saved rule changes without the editor having made the change.
    func changeFromOutside(_ id: UUID, _ change: (inout Rule) -> Void) {
        guard var rule = app.rules.first(where: { $0.id == id }) else { return expect(false, "rule not found") }
        change(&rule)
        app.run(.upsertRule(rule: rule, basedOn: nil))
        pump()
    }

    /// Ended once, with the notice under the action now at `index`, nothing put anywhere and the next key not taken.
    func expectKeysRecordingEnded(_ id: UUID, action index: Int, keys: [KeyCombo]) {
        expect(editor.recording == nil && !engineRecording, "still recording")
        expect(cancels == 1, "cancelled \(cancels) times, not once")
        let actionID = editor.binding(id).wrappedValue.actions[index].id
        let shown = editor.notice(for: .keys(ruleID: id, actionID: actionID))
        expect(shown == RuleEditorSession.RecordingNotice.cancelled.message, "no notice under the action: \(String(describing: shown))")
        expect(!fake.press(.keyboardShortcut(combo: z)), "the next key was taken")
        pump(0.2)
        expect(pressKeys(id) == keys, "the actions are not as in the file: \(pressKeys(id).map(\.key))")
    }

    /// The recording ended once, the editor and the engine agree, the notice stands under the action, and a key pressed now is not taken.
    func expectEndedByAChange(_ rule: (id: UUID, actionID: UUID), listBefore: [KeyCombo], _ what: String) {
        pump()
        expect(editor.recording == nil && !engineRecording, "\(what): still recording")
        expect(cancels == 1, "\(what): cancelled \(cancels) times, not once")
        let shown = editor.notice(for: .keyInSequence(ruleID: rule.id, actionID: rule.actionID, index: 0, keys: combos(rule.id)))
        expect(shown == RuleEditorSession.RecordingNotice.keysChanged.message, "\(what): the notice is not under the action: \(String(describing: shown))")
        let before = combos(rule.id)
        expect(!fake.press(.keyboardShortcut(combo: z)), "\(what): the next key was taken")
        pump(0.2)
        expect(combos(rule.id) == before, "\(what): a key after the end landed in the list: \(combos(rule.id).map(\.key))")
        expect(!before.contains(z), "\(what): the recorded key is in a row")
    }
}

let complexRulesChecks: [Check] = [
    Check(name: "keys: a key recorded for a row lands in that row") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 1)
        h.press(z)
        h.pump(0.2)
        h.expect(h.combos(rule.id) == [a, z, c], "the key is not in row 2: \(h.combos(rule.id).map(\.key))")
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
        h.expect(h.cancels == 0, "a recording that ended by itself was cancelled")
    },
    Check(name: "keys: a new row at the end takes the key") { h in
        let rule = h.savedKeysRule([a, b])
        h.recordKey(rule, at: 2)
        h.press(z)
        h.pump(0.2)
        h.expect(h.combos(rule.id) == [a, b, z], "the key is not appended: \(h.combos(rule.id).map(\.key))")
    },
    Check(name: "keys: the list changes in the draft while a key is recorded (a row removed)") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 2)
        h.editor.update(rule.id) { $0.updateAction(id: rule.actionID) { $0.withKeyCombos([a, c]) } }
        h.expectEndedByAChange(rule, listBefore: [a, b, c], "row removed")
        h.expect(h.combos(rule.id) == [a, c], "the list is not as edited")
    },
    Check(name: "keys: the list changes in the draft while a key is recorded (a row added)") { h in
        let rule = h.savedKeysRule([a, b])
        h.recordKey(rule, at: 1)
        h.editor.update(rule.id) { $0.updateAction(id: rule.actionID) { $0.withKeyCombos([a, b, KeyCombo(key: "", modifiers: [])]) } }
        h.expectEndedByAChange(rule, listBefore: [a, b], "row added")
    },
    Check(name: "keys: a row removed and one added in two steps") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 1)
        h.editor.update(rule.id) { $0.updateAction(id: rule.actionID) { $0.withKeyCombos([a, c]) } }
        h.editor.update(rule.id) { $0.updateAction(id: rule.actionID) { $0.withKeyCombos([a, c, b]) } }
        h.expectEndedByAChange(rule, listBefore: [a, b, c], "removed, then added at the end")
        h.expect(h.combos(rule.id) == [a, c, b], "the list is not as edited")
    },
    Check(name: "keys: a row removed and added back in one edit (the same list again) goes on, in the right row") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 1)
        h.editor.update(rule.id) { draft in
            draft.updateAction(id: rule.actionID) { $0.withKeyCombos([a, c]) }
            draft.updateAction(id: rule.actionID) { $0.withKeyCombos([a, b, c]) }
        }
        h.expect(h.editor.recording != nil && h.engineRecording, "the list is the same: the recording may go on")
        h.press(z)
        h.pump(0.2)
        h.expect(h.combos(rule.id) == [a, z, c], "the key did not land in row 2: \(h.combos(rule.id).map(\.key))")
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
    },
    Check(name: "keys: the action is removed while a key is recorded") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 1)
        h.editor.update(rule.id) { $0.actions = [] }
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for an action that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
        h.expect(!h.fake.press(.keyboardShortcut(combo: z)), "the next key was taken")
        // #129: the action is gone, so nothing is said under it; one put back later must not show an old notice.
        h.expect(h.editor.notice(for: .keys(ruleID: rule.id, actionID: rule.actionID)) == nil, "a notice is kept for an action that is gone")
    },
    Check(name: "keys: the saved rule changes from outside while a key is recorded") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 1)
        guard var outside = h.app.rules.first(where: { $0.id == rule.id }) else { return h.expect(false, "rule not found") }
        outside.actions = [.pressKeys(combos: [c, b])]
        h.app.run(.upsertRule(rule: outside, basedOn: nil))
        h.expectEndedByAChange(rule, listBefore: [a, b, c], "changed from outside")
        h.expect(h.combos(rule.id) == [c, b], "the draft did not follow the saved rule: \(h.combos(rule.id).map(\.key))")
    },
    Check(name: "keys: the rule is deleted from outside while a key is recorded") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 0)
        h.app.run(.deleteRule(id: rule.id))
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for a rule that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "conditions: edited, saved and reloaded they stay") { h in
        h.editor.newRule()
        guard let id = h.editor.selection else { return h.expect(false, "no draft") }
        h.editor.update(id) { draft in
            draft.name = "Down"
            draft.setTrigger(.keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [])))
            draft.actions = [DraftAction(action: .hideFrontApp)]
            draft.addCondition(variable: "navigation")
            draft.addCondition(variable: "insert")
        }
        h.editor.update(id) { draft in
            if let second = draft.conditions.last?.id { draft.updateCondition(id: second) { _ in RuleCondition(variable: "insert", isNegated: true, value: "on") } }
        }
        h.editor.save(id)
        h.expect(h.editor.state(id) == .clean, "the rule did not save: \(h.editor.state(id))")
        let wanted = [RuleCondition(variable: "navigation"), RuleCondition(variable: "insert", isNegated: true, value: "on")]
        h.expect(h.app.rules.first { $0.id == id }?.conditions == wanted, "the saved rule has other conditions: \(String(describing: h.app.rules.first { $0.id == id }?.conditions))")
        h.app.run(.reloadConfig)
        h.pump()
        h.expect(h.app.rules.first { $0.id == id }?.conditions == wanted, "a reload changed the conditions")
        h.expect(h.editor.binding(id).wrappedValue.conditions.map(\.condition) == wanted, "the editor shows other conditions after a reload")
        h.expect(h.editor.state(id) == .clean, "a reload made the draft dirty: \(h.editor.state(id))")
        // Edit one, save, reload.
        h.editor.update(id) { draft in
            if let first = draft.conditions.first?.id { draft.updateCondition(id: first) { _ in RuleCondition(variable: "navigation", isNegated: false, value: "mid") } }
        }
        h.editor.save(id)
        h.app.run(.reloadConfig)
        h.pump()
        h.expect(h.app.rules.first { $0.id == id }?.conditions.first == RuleCondition(variable: "navigation", value: "mid"), "the edited condition did not survive")
        // Remove all: the rule is written as before, with no conditions.
        h.editor.update(id) { draft in for item in draft.conditions { draft.removeCondition(id: item.id) } }
        h.editor.save(id)
        h.app.run(.reloadConfig)
        h.pump()
        h.expect(h.app.rules.first { $0.id == id }?.conditions == [], "conditions came back after they were removed")
    },
    Check(name: "variables: Pause and Turn All Off through the app") { h in
        let rule = Rule(name: "Mode", trigger: .keyboardShortcut(combo: KeyCombo(key: "n", modifiers: [.ctrl, .opt])), actions: [.toggleVariable(name: "navigation")])
        h.app.run(.upsertRule(rule: rule, basedOn: nil))
        h.expect(h.fake.press(.keyboardShortcut(combo: KeyCombo(key: "n", modifiers: [.ctrl, .opt]))), "the rule did not run")
        h.pump()
        h.expect(h.app.status.variablesOn == 1, "the status does not say a variable is on: \(String(describing: h.app.status.variablesOn))")
        if case .variables(let list) = h.app.run(.getVariables) { h.expect(list.map(\.name) == ["navigation"], "the list is \(list)") } else { h.expect(false, "no list") }
        // Turn All Off.
        h.app.run(.turnAllVariablesOff)
        h.pump()
        h.expect(h.app.status.variablesOn == 0, "Turn All Off left \(String(describing: h.app.status.variablesOn))")
        // Pause.
        h.expect(h.fake.press(.keyboardShortcut(combo: KeyCombo(key: "n", modifiers: [.ctrl, .opt]))), "the rule did not run again")
        h.pump()
        h.expect(h.app.status.variablesOn == 1, "not on again")
        h.app.setPaused(true)
        h.pump()
        h.expect(h.app.status.variablesOn == 0, "Pause left \(String(describing: h.app.status.variablesOn))")
        if case .variables(let list) = h.app.run(.getVariables) { h.expect(list.isEmpty, "variables after Pause: \(list)") } else { h.expect(false, "no list") }
        h.expect(!h.fake.press(.keyboardShortcut(combo: KeyCombo(key: "n", modifiers: [.ctrl, .opt]))), "a rule ran while paused")
        h.app.setPaused(false)
        h.pump()
        h.expect(h.app.status.variablesOn == 0, "resuming brought a variable back")
    },
    Check(name: "keys: two Press keys actions swap in the file while the first is recorded (#136)") { h in
        let rule = h.savedKeyActionsRule([a, b])
        h.recordPressKeys(rule, action: 0)
        h.changeFromOutside(rule) { $0.actions.swapAt(0, 1) }
        h.expectKeysRecordingEnded(rule, action: 0, keys: [b, a])
    },
    Check(name: "keys: the key is pressed as the actions swap, before its report arrives (#136)") { h in
        let rule = h.savedKeyActionsRule([a, b])
        h.recordPressKeys(rule, action: 0)
        h.press(z)
        h.changeFromOutside(rule) { $0.actions.swapAt(0, 1) }
        h.pump(0.2)
        h.expect(h.pressKeys(rule) == [b, a], "the recorded key landed in another action: \(h.pressKeys(rule).map(\.key))")
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
    },
    Check(name: "keys: the rule changes outside but not its actions: the recording goes on (#136)") { h in
        let rule = h.savedKeyActionsRule([a, b])
        h.recordPressKeys(rule, action: 1)
        h.changeFromOutside(rule) { $0.name = "Renamed" }
        h.expect(h.editor.recording != nil && h.engineRecording, "the recording ended though the actions did not change")
        h.press(z)
        h.pump(0.2)
        h.expect(h.pressKeys(rule) == [a, z], "the key is not in the second action: \(h.pressKeys(rule).map(\.key))")
    },
    Check(name: "keys: a rule made in this session is renamed outside: the recording goes on (#136)") { h in
        let rule = h.savedKeysRule([a, b])
        h.recordKey(rule, at: 1)
        h.changeFromOutside(rule.id) { $0.name = "Renamed" }
        h.expect(h.editor.recording != nil && h.engineRecording, "the recording ended though the actions did not change")
        h.press(z)
        h.pump(0.2)
        h.expect(h.combos(rule.id) == [a, z], "the key is not in row 2: \(h.combos(rule.id).map(\.key))")
    },
    Check(name: "keys: a rule made in this session changes outside: the notice stands where the editor looks (#137)") { h in
        let rule = h.savedKeysRule([a, b, c])
        h.recordKey(rule, at: 1)
        h.changeFromOutside(rule.id) { $0.actions = [.pressKeys(combos: [c, b])] }
        // What the view asks for: the action as the draft has it now, not as it was when the recording began.
        guard let shownID = h.editor.binding(rule.id).wrappedValue.actions.first?.id else { return h.expect(false, "no action") }
        let shown = h.editor.notice(for: .keyInSequence(ruleID: rule.id, actionID: shownID, index: 0, keys: h.combos(rule.id)))
        h.expect(shown == RuleEditorSession.RecordingNotice.keysChanged.message, "the notice is not shown: \(String(describing: shown))")
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
    },
    Check(name: "keys: an action removed here, then one added in the file: each has its own identity (#136)") { h in
        let rule = h.savedKeyActionsRule([a, b])
        h.editor.update(rule) { $0.removeAction(id: $0.actions[0].id) }
        h.editor.save(rule); h.pump()
        h.expect(h.editor.state(rule) == .clean, "not clean")
        h.changeFromOutside(rule) { $0.actions.append(.sendShortcut(combo: c)) }
        let ids = h.editor.binding(rule).wrappedValue.actions.map(\.id)
        h.expect(Set(ids).count == ids.count, "duplicate ids")
        h.editor.startRecording(.keys(ruleID: rule, actionID: ids[1]))
        h.press(z); h.pump(0.2)
        h.expect(h.pressKeys(rule) == [b, z], "keys \(h.pressKeys(rule).map(\.key)), wanted b z")
        h.editor.update(rule) { $0.removeAction(id: ids[1]) }
        h.expect(h.pressKeys(rule).count == 1, "removing the 2nd left \(h.pressKeys(rule).count) actions")
    },
    Check(name: "keys: the recorded action is deleted in the file: no notice under one added there later (#136)") { h in
        let rule = h.savedKeyActionsRule([a, b])
        h.recordPressKeys(rule, action: 1)
        h.changeFromOutside(rule) { $0.actions.removeLast() }
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
        h.changeFromOutside(rule) { $0.actions.append(.sendShortcut(combo: c)) }
        let id = h.editor.binding(rule).wrappedValue.actions[1].id
        h.expect(h.editor.notice(for: .keys(ruleID: rule, actionID: id)) == nil, "notice under the new action")
    }
]
