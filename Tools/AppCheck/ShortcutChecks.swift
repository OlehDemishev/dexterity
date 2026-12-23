import AppKit
import DexterityCore
import DexterityEngine

/// The Shortcuts window's model (#113): reads on open and when the rules change, holds nothing once closed.
let shortcutChecks: [Check] = [
    Check(name: "shortcuts: the list follows the rules while the window is open and is dropped with it") { h in
        let model = h.app.shortcuts
        h.fake.symbolicHotKeys = nil
        h.expect(model.rows.isEmpty, "rows before the window opened")
        model.open()
        h.expect(model.rows.contains { $0.id == .system(64) && $0.isOn }, "macOS's Spotlight shortcut is not listed")
        let saved = h.savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: "space", modifiers: [.cmd])))
        h.pump()
        h.expect(model.rows.contains { $0.id == .rule(saved.id) && !$0.conflicts.isEmpty },
                 "a saved rule is not listed with its conflict")
        model.filter = .conflicts
        h.expect(model.shown(appName: { $0 }).count == 2, "conflicts only: \(model.shown(appName: { $0 }).count) rows, not 2")
        model.filter = .dexterity
        model.query = "nothing like this"
        h.expect(model.shown(appName: { $0 }).isEmpty, "the search does not filter")

        // Keyboard settings changed outside: seen when the window comes to the front.
        h.fake.symbolicHotKeys = .dictionary(["64": .dictionary(["enabled": .number(0)])])
        model.refresh()
        h.expect(model.rows.contains { $0.id == .system(64) && !$0.isOn }, "the changed setting was not read")

        h.app.run(.setRuleEnabled(id: saved.id, enabled: false))
        h.pump()
        h.expect(model.rows.contains { $0.id == .rule(saved.id) && !$0.isOn }, "a switched-off rule is not shown as off")

        model.select(rule: saved.id)
        h.expect(h.editor.selection == saved.id, "the rule was not selected in the Rules window")

        model.close()
        h.expect(model.rows.isEmpty && model.query.isEmpty, "a closed window kept its list")
        h.app.run(.deleteRule(id: saved.id))
        h.pump()
        h.expect(model.rows.isEmpty, "a closed window read the list again")
    },
    Check(name: "shortcuts: a snippet saved while the window is open marks the rule with its abbreviation") { h in
        let model = h.app.shortcuts
        let saved = h.savedRule(trigger: .typed(";sig"))
        model.open()
        func marks() -> [String] { model.rows.first { $0.id == .rule(saved.id) }?.conflicts ?? ["no row"] }
        h.expect(marks().isEmpty, "marked before there was a snippet: \(marks())")
        h.app.run(.saveSnippet(snippet: Snippet(name: "Signature", abbreviation: ";sig", text: "text"), basedOn: nil), quiet: true)
        h.pump()
        h.expect(marks().count == 1, "the saved snippet did not mark the rule: \(marks())")
        model.close()
        h.app.run(.deleteRule(id: saved.id))
    }
]
