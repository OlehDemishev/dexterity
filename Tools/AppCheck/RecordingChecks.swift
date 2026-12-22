import Foundation
import DexterityCore
import DexterityEngine

/// The rule editor's trigger recording (#5, #134): every way it can start, end or be overtaken, in every order. Each case: the editor
/// and the engine agree afterwards that nothing is recording, a recording ended is ended once (one cancel command at most), and a late
/// outcome lands nowhere.
let recordingChecks: [Check] = [
    Check(name: "recording: cancel") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.expect(h.editor.recording != nil && h.engineRecording, "recording did not start")
        h.resetCommands()
        h.editor.cancelRecording()
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording after a cancel")
        h.expect(h.cancels == 1, "a cancel was sent \(h.cancels) times, not once")
        h.expect(h.editor.notice(for: .trigger(ruleID: rule.id)) != nil, "a cancel the user asked for says so")
    },
    Check(name: "recording: the recorded key arrives after the cancel") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.editor.cancelRecording(silently: true)
        h.press(KeyCombo(key: "q", modifiers: [.ctrl]))
        h.pump(0.2)
        h.expect(h.editor.recording == nil && !h.engineRecording, "a late key started or kept a recording")
        h.expect(h.editor.binding(rule.id).wrappedValue.trigger == .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])),
                 "a key after the cancel changed the trigger")
    },
    Check(name: "recording: the key arrives, then at once a cancel (the engine held the outcome)") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.press(KeyCombo(key: "q", modifiers: [.ctrl]))
        h.editor.cancelRecording(silently: true)
        h.pump(0.2)
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
        h.expect(h.editor.binding(rule.id).wrappedValue.trigger == .keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.ctrl])),
                 "the key that was recorded before the cancel was lost")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times")
    },
    Check(name: "recording: the key arrives while recording") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        h.press(KeyCombo(key: "q", modifiers: [.ctrl]))
        h.pump(0.2)
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording after the key")
        h.expect(h.editor.binding(rule.id).wrappedValue.trigger == .keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.ctrl])), "the key was not recorded")
        h.expect(h.cancels == 0, "a recording that ended by itself was cancelled \(h.cancels) times")
    },
    Check(name: "recording: the key of a Press keys action") { h in
        let rule = h.savedRule(keys: true)
        guard let action = rule.actionID else { return h.expect(false, "no action") }
        h.editor.startRecording(.keys(ruleID: rule.id, actionID: action))
        h.press(KeyCombo(key: "z", modifiers: [.opt]))
        h.pump(0.2)
        let actions = h.editor.binding(rule.id).wrappedValue.actions
        h.expect(actions.first?.action == .sendShortcut(combo: KeyCombo(key: "z", modifiers: [.opt])), "the recorded keys are not in the action")
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
    },
    Check(name: "recording: remove the action while recording its keys") { h in
        let rule = h.savedRule(keys: true)
        guard let action = rule.actionID else { return h.expect(false, "no action") }
        h.editor.startRecording(.keys(ruleID: rule.id, actionID: action))
        h.resetCommands()
        h.editor.update(rule.id) { $0.actions = [] }
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for an action that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: remove the action through the binding") { h in
        let rule = h.savedRule(keys: true)
        guard let action = rule.actionID else { return h.expect(false, "no action") }
        h.editor.startRecording(.keys(ruleID: rule.id, actionID: action))
        h.resetCommands()
        var draft = h.editor.binding(rule.id).wrappedValue
        draft.actions = []
        h.editor.binding(rule.id).wrappedValue = draft
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for an action that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: delete the rule while recording") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        h.editor.delete(rule.id)
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for a rule that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: revert a new rule while recording") { h in
        h.editor.newRule()
        guard let id = h.editor.selection else { return h.expect(false, "no draft") }
        h.editor.startRecording(.trigger(ruleID: id))
        h.resetCommands()
        h.editor.discardChanges(id)
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for a draft that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: revert a changed rule while recording") { h in
        let rule = h.savedRule()
        h.editor.update(rule.id) { $0.name = "Changed" }
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        h.editor.discardChanges(rule.id)
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: save while recording") { h in
        let rule = h.savedRule()
        h.editor.update(rule.id) { $0.name = "Changed" }
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        h.editor.save(rule.id)
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording after a save")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: reload the configuration while recording") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        h.app.run(.reloadConfig)
        h.pump()
        // The rule is still in the file: the recording may go on or end, but the two must agree and nothing recurses.
        h.expect(h.editor.recording != nil || !h.engineRecording, "the engine records, the editor does not know")
        h.editor.cancelRecording(silently: true)
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording after the cancel")
        h.expect(h.cancels <= 1, "cancelled \(h.cancels) times")
    },
    Check(name: "recording: the file changes outside and the rule is gone") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        let folder = h.fake.root.appendingPathComponent("rules", isDirectory: true)
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
        h.app.run(.reloadConfig)
        h.pump()
        h.expect(!h.app.rules.contains { $0.id == rule.id }, "the rule is still there (the check did not change the file)")
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording for a rule that is gone")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times, not once")
    },
    Check(name: "recording: start a second one") { h in
        let first = h.savedRule()
        let second = h.savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: "c", modifiers: [.cmd])))
        h.editor.startRecording(.trigger(ruleID: first.id))
        h.resetCommands()
        h.editor.startRecording(.trigger(ruleID: second.id))
        h.expect(h.editor.recording == .trigger(ruleID: second.id), "the second recording is not the one in progress")
        h.expect(h.engineRecording, "the engine does not record for the second")
        h.expect(h.cancels == 1 && h.starts == 1, "\(h.cancels) cancels and \(h.starts) starts, one of each expected")
        h.press(KeyCombo(key: "q", modifiers: [.ctrl]))
        h.pump(0.2)
        h.expect(h.editor.binding(second.id).wrappedValue.trigger == .keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.ctrl])), "the key did not land in the second rule")
        h.expect(h.editor.binding(first.id).wrappedValue.trigger == .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])), "the key landed in the first rule")
    },
    Check(name: "recording: change the selection while recording") { h in
        let first = h.savedRule()
        _ = h.savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: "c", modifiers: [.cmd])))
        h.editor.startRecording(.trigger(ruleID: first.id))
        h.resetCommands()
        h.editor.cancelRecording(silently: true)   // what the window does on a change of selection
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times")
    },
    Check(name: "recording: the window goes inactive and stays so") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.resetCommands()
        h.editor.windowActivityChanged(active: false)
        h.pump(0.8)
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording in a window that is not active")
        h.expect(h.cancels == 1, "cancelled \(h.cancels) times")
    },
    Check(name: "recording: the window goes inactive and comes back") { h in
        let rule = h.savedRule()
        h.editor.startRecording(.trigger(ruleID: rule.id))
        h.editor.windowActivityChanged(active: false)
        h.editor.windowActivityChanged(active: true)
        h.pump(0.8)
        h.expect(h.editor.recording != nil && h.engineRecording, "a short loss of focus ended the recording")
        h.editor.cancelRecording(silently: true)
    },
    Check(name: "recording: start, cancel and start again many times") { h in
        let rule = h.savedRule()
        for _ in 0..<5 {
            h.editor.startRecording(.trigger(ruleID: rule.id))
            h.editor.startRecording(.trigger(ruleID: rule.id))
            h.editor.cancelRecording()
            h.editor.cancelRecording()
        }
        h.pump(0.2)
        h.expect(h.editor.recording == nil && !h.engineRecording, "still recording")
    },
]
