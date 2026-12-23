import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The drawing is not remembered in any defaults domain.
final class MemoryKeyboardPreferences: KeyboardViewPreferences {
    var fullSize = false
    var form = KeyboardForm.ansi
}

private let rightCommand: UInt32 = 0xE7
private let capsLock: UInt32 = 0x39
private let escape: UInt32 = 0x29

extension Harness {
    /// The Keyboard window's model, as with its window open. Without the first-run rules.
    func openKeyboard() -> KeyboardWindowModel {
        for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }
        app.keyboardPreferences = MemoryKeyboardPreferences()
        let model = app.keyboard
        model.open()
        return model
    }

    var savedRemaps: [KeyRemap] {
        if case .keyRemaps(let state) = app.engine.execute(.listKeyRemaps, from: .ui) { return state.remaps }
        return []
    }
}

let keyboardChecks: [Check] = [
    Check(name: "keyboard: right Command switches the language and goes back to usual") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        h.expect(model.choice == .asUsual, "not as usual at first")
        model.choose(.language)
        h.expect(h.app.rules.filter { $0.trigger == .modifierTap(key: .rightCommand) }.map(\.actions) == [[.switchLayout(target: .next)]],
                 "no language rule: \(h.app.rules.map(\.trigger))")
        h.expect(model.choice == .language && model.error == nil, "shown: \(String(describing: model.choice)) \(model.error ?? "")")
        h.expect(model.notes.contains(.oneLayout) && model.notes.contains(.passwordFields), "notes: \(model.notes)")
        h.expect(!model.notes.contains(.losesOwnFunction), "a modifier keeps working")
        model.choose(.asUsual)
        h.expect(h.app.rules.isEmpty && model.choice == .asUsual, "the rule stayed")
        model.close()
    },
    Check(name: "keyboard: right Command remapped to Escape, then changed to the language") { h in
        h.app.run(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: rightCommand, toUsage: escape)]), quiet: true)
        let model = h.openKeyboard()
        model.selection = rightCommand
        h.expect(model.choice == .otherKey && model.target == escape, "not shown as another key: \(String(describing: model.choice))")
        model.choose(.language)
        h.pump()
        h.expect(h.savedRemaps.isEmpty, "the remap stayed: \(h.savedRemaps)")
        h.expect(h.app.rules.map(\.trigger) == [.modifierTap(key: .rightCommand)], "rules: \(h.app.rules.map(\.trigger))")
        h.expect(model.choice == .language && model.error == nil, "shown: \(String(describing: model.choice)) \(model.error ?? "")")
        model.close()
    },
    Check(name: "keyboard: Caps Lock is a remap to F18 with its rule, and another key replaces both") { h in
        let model = h.openKeyboard()
        model.selection = capsLock
        model.choose(.language)
        h.expect(h.savedRemaps.map(\.toUsage) == [HyperKeyChoice.f18Usage] && h.app.rules.count == 1,
                 "remaps \(h.savedRemaps), rules \(h.app.rules.count) \(model.error ?? "")")
        h.expect(model.choice == .language && model.notes.contains(.losesOwnFunction), "shown: \(String(describing: model.choice))")
        model.choose(.otherKey)
        h.expect(model.choice == .otherKey && h.app.rules.count == 1, "written before a key was chosen")
        model.choose(target: escape)
        h.expect(h.savedRemaps.map(\.toUsage) == [escape] && h.app.rules.isEmpty, "remaps \(h.savedRemaps), rules \(h.app.rules.count)")
        h.expect(model.target == escape, "shown: \(String(describing: model.target))")
        model.close()
    },
    Check(name: "keyboard: an action is written only when it is complete, typed text only on Save") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        model.choose(.action)
        h.pump()
        h.expect(h.app.rules.isEmpty && model.choice == .action, "written without an action")
        guard let id = model.actionDraft else { return h.expect(false, "no draft") }
        model.editor.update(id) { _ = $0.addAction(.openApp) }
        h.pump()
        h.expect(h.app.rules.isEmpty, "written without an app")
        model.editor.update(id) { draft in draft.updateAction(id: draft.actions[0].id) { $0.withTextParameter("com.example.app") } }
        h.pump()
        h.expect(h.app.rules.map(\.actions) == [[.openApp(bundleID: "com.example.app")]], "not written: \(h.app.rules.count) \(model.error ?? "")")
        guard let rule = h.app.rules.first else { return }
        h.expect(model.actionDraft == rule.id && model.choice == .action, "the saved rule is not the one edited")

        model.editor.update(rule.id) { _ = $0.addAction(.runShell) }
        h.pump()
        model.editor.update(rule.id) { draft in draft.updateAction(id: draft.actions[1].id) { $0.withTextParameter("echo half") } }
        h.pump()
        h.expect(h.app.rules.first?.actions.count == 1, "a typed command was written without Save")
        h.expect(model.needsSaveButton && model.canSaveAction, "no Save button")
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.first?.actions.count == 2 && !model.hasUnsavedAction, "Save did not write: \(model.error ?? "")")
        h.expect(h.app.status.waitingRules == 0, "a rule made here waits for approval")

        model.choose(.language)
        h.expect(model.confirmation != nil && h.app.rules.first?.actions.count == 2, "an action was replaced without asking")
        model.cancelConfirmation()
        model.choose(.asUsual)
        h.expect(h.app.rules.count == 1, "deleted without asking")
        model.confirm()
        h.expect(h.app.rules.isEmpty && model.choice == .asUsual, "not deleted after yes: \(model.error ?? "")")
        model.close()
    },
    Check(name: "keyboard: a change from elsewhere shows at once and is never overwritten; the Rules window's draft stays") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        let rule = Rule(name: "Mine", trigger: .modifierTap(key: .rightCommand), actions: [.switchLayout(target: .next)])
        h.app.run(.upsertRule(rule: rule), quiet: true)
        h.pump()
        h.expect(model.choice == .language, "not shown: \(String(describing: model.choice))")

        h.editor.selection = rule.id
        h.editor.update(rule.id) { $0.name = "Draft in the Rules window" }
        model.choose(.asUsual)
        h.pump()
        h.expect(h.app.rules.isEmpty, "not deleted")
        h.expect(h.editor.draft(rule.id)?.name == "Draft in the Rules window", "the open draft was lost")
        h.editor.discardChanges(rule.id)

        h.app.run(.upsertRule(rule: rule), quiet: true)
        h.app.run(.setRuleEnabled(id: rule.id, enabled: false), quiet: true)
        h.pump()
        h.expect(model.choice == nil, "a switched-off rule offers choices")
        model.choose(.asUsual)
        h.expect(h.app.rules.count == 1, "a key set up elsewhere was written")

        // Edited in the file, and clicked before the watcher says so.
        h.app.run(.deleteRule(id: rule.id), quiet: true)
        h.pump()
        h.expect(model.choice == .asUsual, "not as usual")
        h.fake.writeKeyboardSettings(["keyRemaps": #"[{"fromUsage":231,"toUsage":41,"keyboards":"builtIn"}]"#])
        model.choose(.language)
        h.expect(h.app.rules.isEmpty && model.error != nil, "written over a change in the file")
        h.expect(h.savedRemaps.count == 1, "the file's remap is gone: \(h.savedRemaps)")
        model.close()
    },
    Check(name: "keyboard: when the second write fails the first is taken back and the window says so") { h in
        // A list with a key that becomes itself cannot be saved: the remap write fails after the rule write.
        h.fake.writeKeyboardSettings(["keyRemaps": #"[{"fromUsage":4,"toUsage":4}]"#])
        h.app.run(.reloadConfig, quiet: true)
        let model = h.openKeyboard()
        model.selection = capsLock
        model.choose(.language)
        h.pump()
        h.expect(h.app.rules.isEmpty, "the rule was left behind")
        h.expect(model.error != nil && model.choice == .asUsual, "said nothing: \(model.error ?? "nil")")
        model.close()
    },
    Check(name: "keyboard: two editors record one at a time, and each gets its own outcome") { h in
        let model = h.openKeyboard()
        h.editor.newRule()
        guard let id = h.editor.selection else { return h.expect(false, "no draft") }
        h.editor.startRecording(.trigger(ruleID: id))
        model.selection = rightCommand
        model.choose(.action)
        guard let draft = model.actionDraft else { return h.expect(false, "no draft") }
        model.editor.update(draft) { _ = $0.addAction(.sendShortcut) }
        guard let action = model.editor.draft(draft)?.actions.first else { return }
        model.editor.startRecording(.keys(ruleID: draft, actionID: action.id))
        h.expect(h.editor.recording == nil, "two recordings at once")
        h.press(KeyCombo(key: "c", modifiers: [.cmd]))
        h.pump(0.3)
        h.expect(h.app.rules.map(\.actions) == [[.sendShortcut(combo: KeyCombo(key: "c", modifiers: [.cmd]))]],
                 "the recorded key is not in the rule: \(h.app.rules.map(\.actions))")
        h.expect(h.editor.draft(id)?.trigger == nil, "the other window got the key")
        model.close()
    }
]
