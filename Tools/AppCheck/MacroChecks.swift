import AppKit
import Combine
import SwiftUI
import DexterityCore
import DexterityEngine

/// A rule with a "Play macro" action, not saved yet.
@MainActor
private func macroDraft(_ h: Harness, steps: [MacroStep] = []) -> (rule: UUID, action: UUID) {
    h.editor.newRule()
    guard let id = h.editor.selection else { h.expect(false, "no new draft"); return (UUID(), UUID()) }
    let action = DraftAction(action: .playMacro(macro: Macro(steps: steps)))
    h.editor.update(id) { draft in
        draft.name = "Macro"
        draft.setTrigger(.keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.ctrl])))
        draft.actions = [action]
    }
    return (id, action.id)
}

private func key(_ key: String) -> MacroStep { .key(combo: KeyCombo(key: key, modifiers: []), app: nil) }

/// The action "Play macro" in the rule editor (#114): the app's real `RuleEditorModel` on the engine of fakes.
let macroChecks: [Check] = [
    Check(name: "macro: steps are added, changed, moved and removed, and the rule is saved") { h in
        let (rule, action) = macroDraft(h)
        h.expect(h.editor.session.draft(for: rule)?.problems.isEmpty == false, "a macro with no step can be saved")
        for kind in MacroStepKind.allCases { h.editor.addMacroStep(ruleID: rule, actionID: action, kind) }
        h.editor.editMacroStep(ruleID: rule, actionID: action, at: 0) { $0 = key("a") }
        h.editor.editMacroStep(ruleID: rule, actionID: action, at: 1) { $0 = $0.with(app: "com.apple.Safari") }
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.move(at: 2, by: -1) }
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.origin = .screen }
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.remove(at: 1) }
        let expected = Macro(steps: [key("a"), .click(MacroClick(app: "com.apple.Safari"))], origin: .screen)
        h.expect(h.editor.macro(ruleID: rule, actionID: action) == expected, "wrong steps")
        h.editor.save(rule)
        h.expect(h.editor.state(rule) == .clean, "the rule did not save")
        h.expect(h.editor.session.savedRule(rule)?.actions == [.playMacro(macro: expected)], "another macro was saved")
    },

    Check(name: "macro: 200 steps and no more") { h in
        let (rule, action) = macroDraft(h, steps: Array(repeating: key("a"), count: 199))
        h.editor.addMacroStep(ruleID: rule, actionID: action, .click)
        h.editor.addMacroStep(ruleID: rule, actionID: action, .click)
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps.count == 200, "not 200 steps")
        h.editor.save(rule)
        h.expect(h.editor.state(rule) == .clean, "200 steps did not save")
    },

    Check(name: "macro: the three choices for pauses, and Keep puts them back") { h in
        let steps: [MacroStep] = [key("a"), .pause(seconds: 2), key("b")]
        let (rule, action) = macroDraft(h, steps: steps)
        @MainActor func now() -> [MacroStep]? { h.editor.macro(ruleID: rule, actionID: action)?.steps }
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .keep, "not Keep at first")
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .leaveOut), "leave out refused")
        h.expect(now() == [key("a"), key("b")], "pauses left in")
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .same(seconds: 0.5)), "same refused")
        h.expect(now() == [key("a"), .pause(seconds: 0.5), key("b")], "not the same pause")
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .same(seconds: 0.5), "the choice is not shown")
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .keep), "keep refused")
        h.expect(now() == steps, "the pauses did not come back")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .leaveOut)
        h.editor.addMacroStep(ruleID: rule, actionID: action, .key)
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .keep, "after an edit the steps are the new ones")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .keep)
        h.expect(now()?.count == 3, "an edit was undone by Keep")
    },

    Check(name: "macro: a choice of the pauses that changes no step still shows") { h in
        let (rule, action) = macroDraft(h, steps: [key("a")])
        var changes = 0
        let watch = h.editor.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .same(seconds: 1)), "refused")
        h.expect(changes > 0, "the picker is not told")
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .same(seconds: 1), "the choice is lost")
    },

    Check(name: "macro: steps edited and edited back do not bring old pauses back") { h in
        let steps: [MacroStep] = [key("a"), .pause(seconds: 2), key("b")]
        let (rule, action) = macroDraft(h, steps: steps)
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .leaveOut)
        h.editor.addMacroStep(ruleID: rule, actionID: action, .click)
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.remove(at: 2) }
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .keep, "the old choice came back")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .keep)
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps == [key("a"), key("b")], "the old pauses came back")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .same(seconds: 1))
        h.editor.discardChanges(rule)
        h.expect(h.editor.macroPauseBases.isEmpty, "steps are kept after the changes were discarded")
    },

    Check(name: "macro: a recorded key goes into its step, and a change of the steps ends the recording") { h in
        let (rule, action) = macroDraft(h, steps: [key("a"), key("b")])
        @MainActor func steps() -> [MacroStep] { h.editor.macro(ruleID: rule, actionID: action)?.steps ?? [] }
        h.editor.startRecording(.macroKey(ruleID: rule, actionID: action, index: 1, steps: steps()))
        h.press(KeyCombo(key: "z", modifiers: [.cmd]))
        h.pump()
        h.expect(steps() == [key("a"), .key(combo: KeyCombo(key: "z", modifiers: [.cmd]), app: nil)], "not recorded into step 2")
        h.expect(h.editor.recording == nil, "still recording")
        h.editor.startRecording(.macroKey(ruleID: rule, actionID: action, index: 0, steps: steps()))
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.move(at: 0, by: 1) }
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "the recording went on for other steps")
        let before = steps()
        h.press(KeyCombo(key: "q", modifiers: [.cmd]))
        h.pump()
        h.expect(steps() == before, "a key landed in a step it was not recorded for")
    },
]

/// Part of `AppCheck --render DIR`: the rule editor with a macro (made-up steps).
@MainActor
func renderMacroEditor(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let (rule, _) = macroDraft(harness, steps: [
        .key(combo: KeyCombo(key: "c", modifiers: [.cmd]), app: "com.apple.Safari"), .pause(seconds: 1.5),
        .click(MacroClick(button: .left, x: 240, y: 118, count: 2)), .key(combo: KeyCombo(key: "v", modifiers: [.cmd]), app: nil),
        .click(MacroClick(button: .right, x: -12, y: 2048))
    ])
    let size = NSSize(width: 640, height: 1150)
    let view = RuleDetailView(ruleID: rule)
        .environmentObject(harness.editor)
        .environmentObject(harness.app)
        .environmentObject(InstalledApps())
        .environment(\.locale, Loc.locale)
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: view)
    // Never ordered in: only a place for the views to be laid out and drawn.
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    for _ in 0..<5 {
        host.layoutSubtreeIfNeeded()
        harness.pump(0.1)
    }
    guard let rep = pictureRep(size) else { return 1 }
    host.cacheDisplay(in: host.bounds, to: rep)
    let name = "macro-editor-\(language)\(dark ? "-dark" : "")"
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        print("drawn \(name)")
    }
    window.contentView = nil
    return 0
}
