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
    /// The Keyboard section's model, as with its window open. Without the first-run rules.
    func openKeyboard() -> KeyboardWindowModel {
        for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }
        app.keyboardPreferences = MemoryKeyboardPreferences()
        let model = app.keyboard
        model.open()
        return model
    }

    /// Adds an action to the draft of the selected key, with its text if it takes one.
    func add(_ model: KeyboardWindowModel, _ kind: ActionKind, _ text: String?) {
        guard let id = model.actionDraft else { return expect(false, "no draft") }
        model.editor.update(id) { _ = $0.addAction(kind) }
        if let text {
            model.editor.update(id) { draft in draft.updateAction(id: draft.actions[draft.actions.count - 1].id) { $0.withTextParameter(text) } }
        }
        pump()
    }

    func completeOpenApp(_ model: KeyboardWindowModel) { add(model, .openApp, "com.example.app") }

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
    Check(name: "keyboard: Caps Lock is a remap to F19 with its rule, and another key replaces both") { h in
        let model = h.openKeyboard()
        model.selection = capsLock
        model.choose(.language)
        h.expect(h.savedRemaps.map(\.toUsage) == [HyperKeyChoice.f19Usage] && h.app.rules.count == 1,
                 "remaps \(h.savedRemaps), rules \(h.app.rules.count) \(model.error ?? "")")
        h.expect(model.choice == .language && model.notes.contains(.capsIdle), "shown: \(String(describing: model.choice))")
        model.choose(.otherKey)
        h.expect(model.choice == .otherKey && h.app.rules.count == 1, "written before a key was chosen")
        model.choose(target: escape)
        h.expect(h.savedRemaps.map(\.toUsage) == [escape] && h.app.rules.isEmpty, "remaps \(h.savedRemaps), rules \(h.app.rules.count)")
        h.expect(model.target == escape, "shown: \(String(describing: model.target))")
        model.close()
    },
    Check(name: "keyboard: an action is written only with Save, and replaced or deleted as asked") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        model.choose(.action)
        h.pump()
        h.expect(h.app.rules.isEmpty && model.choice == .action, "written without an action")
        h.completeOpenApp(model)
        h.expect(h.app.rules.isEmpty && model.canSaveAction, "written without Save")
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.map(\.actions) == [[.openApp(bundleID: "com.example.app")]], "not written: \(model.error ?? "")")
        h.expect(model.choice == .action && !model.canSaveAction && !model.isUnsaved(rightCommand), "the saved rule is not shown as saved")

        h.add(model, .runShell, "echo half")
        h.expect(h.app.rules.first?.actions.count == 1 && model.canSaveAction, "written without Save")
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.first?.actions.count == 2 && model.confirmation == nil, "Save did not write: \(model.error ?? "")")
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
    Check(name: "keyboard: unsaved actions stay with their key, through another key and a closed window") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        model.choose(.action)
        h.add(model, .runShell, "long script")
        model.selection = 0x04
        h.expect(model.unsavedKeys == [rightCommand] && model.listedKeys.contains(rightCommand), "the key is not marked")
        model.close()
        model.open()
        model.selection = rightCommand
        h.expect(model.choice == .action && model.actionDraft.flatMap { model.editor.draft($0) }?.actions.count == 1, "the typed command is gone")
        model.choose(.language)
        h.expect(h.app.rules.isEmpty, "written over unsaved actions without asking")
        model.cancelConfirmation()
        h.expect(model.choice == .action && model.isUnsaved(rightCommand), "Cancel lost the actions")
        model.choose(.language)
        model.confirm()
        h.expect(model.choice == .language && model.unsavedKeys.isEmpty, "Discard did not go on: \(model.error ?? "")")
        model.close()
    },
    Check(name: "keyboard: removing the last action leaves Save off with a reason") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        model.choose(.action)
        h.completeOpenApp(model)
        model.saveAction()
        h.pump()
        guard let id = model.actionDraft else { return h.expect(false, "no draft") }
        model.editor.update(id) { draft in draft.removeAction(id: draft.actions[0].id) }
        h.pump()
        h.expect(!model.canSaveAction && model.actionProblem != nil, "Save is on, or nothing says why it is off")
        h.expect(h.app.rules.count == 1 && model.roleText(rightCommand) != "", "the key's state is gone")
        model.close()
    },
    Check(name: "keyboard: an action draft never writes over what was made elsewhere meanwhile") { h in
        let model = h.openKeyboard()
        model.selection = rightCommand
        model.choose(.action)
        h.add(model, .runShell, "b")
        let mine = Rule(name: "Mine", trigger: .modifierTap(key: .rightCommand), actions: [.runShell(command: "precious")])
        h.app.run(.upsertRule(rule: mine), quiet: true)
        h.pump()
        h.expect(model.draftIsStale && !model.canSaveAction && model.choice == .action, "the change elsewhere is not said")
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.map(\.actions) == [mine.actions], "Save overwrote: \(h.app.rules.map(\.actions))")
        model.discardDraft()
        h.expect(!model.draftIsStale && model.actionDraft.flatMap { model.editor.draft($0) }?.actions.map(\.action) == mine.actions,
                 "Start Again does not show what is there")

        // In the file, just before Save: nothing is written and the draft stays.
        h.app.run(.deleteRule(id: mine.id), quiet: true)
        h.pump()
        model.discardDraft()
        model.choose(.action)
        h.completeOpenApp(model)
        h.fake.writeKeyboardSettings(["keyRemaps": #"[{"fromUsage":231,"toUsage":41,"keyboards":"all"}]"#])
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.isEmpty && h.savedRemaps.count == 1 && model.error != nil, "written over a change in the file")
        h.expect(model.isUnsaved(rightCommand), "the draft is gone")
        model.close()
    },
    Check(name: "keyboard: a switch to one layout can be chosen and saved, and reads as an action") { h in
        h.fake.keyboardLayouts = madeUpLayouts
        let model = h.openKeyboard()
        model.editor.refreshLayouts()
        model.selection = rightCommand
        model.choose(.action)
        h.add(model, .switchLayout, nil)
        guard let id = model.actionDraft else { return h.expect(false, "the editor is gone before a layout can be chosen") }
        let chosen = Action.switchLayout(target: .chosen(id: "com.example.layout.german"))
        model.editor.update(id) { draft in draft.updateAction(id: draft.actions[0].id) { _ in chosen } }
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.map(\.actions) == [[chosen]] && model.choice == .action, "not saved as an action: \(model.error ?? "")")
        model.close()
    },
    Check(name: "keyboard: a failed write is one attempt, keeps the draft and costs no backup") { h in
        let model = h.openKeyboard()
        let backups = h.app.engine.store.root.appendingPathComponent("backups")
        for n in 1...40 {
            try? "old".write(to: backups.appendingPathComponent(String(format: "default-20200101-000000-%03d.json", n)), atomically: true, encoding: .utf8)
        }
        func old() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []).filter { $0.hasPrefix("default-2020") }.count }
        model.selection = rightCommand
        model.choose(.action)
        h.completeOpenApp(model)
        let folder = h.app.engine.store.ruleFileURL("default").deletingLastPathComponent()
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        var saves = 0, loads = 0
        h.app.onCommand = { command in
            if case .upsertRule = command { saves += 1 }
            if case .reloadConfig = command { loads += 1 }
        }
        model.saveAction()
        h.pump(1.0)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        h.expect(saves == 1 && loads == 1, "saves \(saves), loads \(loads)")
        h.expect(old() == 40, "backups were pruned: \(old())")
        h.expect(model.error != nil && model.isUnsaved(rightCommand), "the draft is gone or nothing is said")
        model.close()
    },
    Check(name: "keyboard: a remap that cannot be written takes the rule back and keeps the typed action") { h in
        let model = h.openKeyboard()
        h.app.run(.saveKeyRemaps(remaps: []), quiet: true)
        model.selection = capsLock
        model.choose(.action)
        h.add(model, .runShell, "long script")
        let folder = h.app.engine.store.modulesDirectory
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        model.saveAction()
        h.pump()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        h.expect(h.app.rules.isEmpty && h.savedRemaps.isEmpty, "something was left behind: \(h.app.rules.count) \(h.savedRemaps)")
        h.expect(model.error != nil, "a failed write of the remap is reported as done")
        h.expect(model.choice == .action && model.isUnsaved(capsLock) && model.canSaveAction, "the typed command is lost")
        model.close()
    },
    Check(name: "keyboard: a remap list the engine refuses offers no role that needs it") { h in
        h.fake.writeKeyboardSettings(["keyRemaps": #"[{"fromUsage":4,"toUsage":4}]"#])
        h.app.run(.reloadConfig, quiet: true)
        let model = h.openKeyboard()
        model.selection = capsLock
        h.expect(model.refusal(.language) != nil && model.refusal(.action) != nil, "a role the plan refuses is offered")
        var saves = 0
        h.app.onCommand = { if case .upsertRule = $0 { saves += 1 } }
        model.choose(.language)
        model.choose(.action)
        h.pump()
        h.expect(saves == 0 && model.actionDraft == nil, "saves \(saves)")
        model.close()
    },
    Check(name: "keyboard: Caps Lock back to usual, the deletion fails") { h in
        let model = h.openKeyboard()
        model.selection = capsLock
        model.choose(.language)
        let folder = h.app.engine.store.ruleFileURL("default").deletingLastPathComponent()
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        model.choose(.asUsual)
        h.pump()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        h.expect(model.choice == .language && model.error != nil && h.savedRemaps.count == 1, "not taken back")
        model.close()
    },
    Check(name: "keyboard: Caps Lock whose rule is gone or off says so and is one click from usual") { h in
        let model = h.openKeyboard()
        model.selection = capsLock
        model.choose(.language)
        h.expect(model.notes.contains(.capsIdle) && !model.doesNothing(capsLock), "notes \(model.notes)")
        let id = h.app.rules[0].id
        h.app.run(.setRuleEnabled(id: id, enabled: false), quiet: true)
        h.pump()
        h.expect(model.warnedNote == .capsDoesNothing, "off: \(model.notes)")
        model.releaseCapsLock()
        h.expect(h.savedRemaps.isEmpty && h.app.rules.count == 1, "the switched-off rule was touched: \(h.app.rules.count) \(model.error ?? "")")

        h.app.run(.deleteRule(id: id), quiet: true)
        h.pump()
        model.choose(.language)
        h.app.run(.deleteRule(id: h.app.rules[0].id), quiet: true)
        h.pump()
        h.expect(model.warnedNote == .capsDoesNothing && model.choice == nil && model.listedKeys == [capsLock],
                 "deleted: \(String(describing: model.choice)) \(model.notes)")
        model.choose(.asUsual)
        h.expect(h.savedRemaps.isEmpty && model.choice == .asUsual, "not repaired: \(model.error ?? "")")
        model.close()
    },
    Check(name: "keyboard: a real F19 rule leaves Caps Lock free to be another key") { h in
        let model = h.openKeyboard()
        h.app.run(.upsertRule(rule: Rule(name: "x", trigger: .keyboardShortcut(combo: KeyCombo(key: "f19", modifiers: [])), actions: [.hideFrontApp])), quiet: true)
        h.pump()
        model.selection = capsLock
        h.expect(model.choice == .asUsual && model.refusal(.otherKey) == nil, "Caps Lock cannot become another key")
        h.expect(model.refusal(.language) != nil, "a role that needs F19 is offered")
        model.choose(.otherKey)
        model.choose(target: escape)
        h.expect(h.savedRemaps.map(\.toUsage) == [escape] && h.app.rules.count == 1, "not remapped: \(model.error ?? "")")
        model.close()
    },
    Check(name: "keyboard: a named language rule that may run from outside is deleted only after yes") { h in
        let model = h.openKeyboard()
        h.app.run(.upsertRule(rule: Rule(name: "Mine, used by a shortcut", trigger: .modifierTap(key: .rightCommand),
                                         actions: [.switchLayout(target: .next)], allowExternalRun: true)), quiet: true)
        h.pump()
        model.selection = rightCommand
        model.choose(.asUsual)
        h.expect(model.confirmation != nil && h.app.rules.count == 1, "deleted without a question")
        model.confirm()
        h.expect(h.app.rules.isEmpty, "not deleted after yes")
        model.close()
    },
    Check(name: "keyboard: one warning with a sign at most") { h in
        let model = h.openKeyboard()
        model.selection = 0x04
        model.choose(.language)
        h.expect(model.warnedNote == .typingKey && model.notes.filter(\.isWarning) == [.typingKey, .oneLayout], "notes \(model.notes)")
        h.expect(!model.notes.contains(.losesOwnFunction), "said twice")
        model.selection = 0x3A
        h.expect(model.notes.isEmpty, "a note for a key that is as usual: \(model.notes)")
        model.choose(.otherKey)
        h.expect(!model.notes.contains(.functionKeys), "claims how a remap of F1 works")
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
        // A name the user gave: asked first.
        model.choose(.asUsual)
        h.expect(model.confirmation != nil, "a named rule deleted without a question")
        model.confirm()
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
    Check(name: "keyboard: two editors record one at a time, and each gets its own outcome") { h in
        let model = h.openKeyboard()
        defer { model.close() }
        h.editor.newRule()
        guard let id = h.editor.selection else { return h.expect(false, "no draft") }
        h.editor.startRecording(.trigger(ruleID: id))
        model.selection = rightCommand
        model.choose(.action)
        guard let draft = model.actionDraft else { return h.expect(false, "no draft") }
        model.editor.update(draft) { _ = $0.addAction(.sendShortcut) }
        guard let action = model.editor.draft(draft)?.actions.first else { return h.expect(false, "no action") }
        model.editor.startRecording(.keys(ruleID: draft, actionID: action.id))
        h.expect(h.editor.recording == nil, "two recordings at once")
        h.press(KeyCombo(key: "c", modifiers: [.cmd]))
        h.pump(0.3)
        model.saveAction()
        h.pump()
        h.expect(h.app.rules.map(\.actions) == [[.sendShortcut(combo: KeyCombo(key: "c", modifiers: [.cmd]))]],
                 "the recorded key is not in the rule: \(h.app.rules.map(\.actions))")
        h.expect(h.editor.draft(id)?.trigger == nil, "the other window got the key")
    }
]
