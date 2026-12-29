import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Links of other apps may run a rule (`allowExternalRun`): the Rules section says so and can end it, the page Keys says so (#153).
let outsideRunChecks: [Check] = [
    Check(name: "outside run: the rule says that links may run it, and its switch ends that with Save") { h in
        let plain = h.savedRule().id
        let rule = Rule(name: "Hide", trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.ctrl])), actions: [.hideFrontApp],
                        allowExternalRun: true)
        h.app.run(.upsertRule(rule: rule), quiet: true); h.pump()
        h.expect(!h.editor.showsOutsideRun(plain), "a rule that links may not run says they may")
        h.expect(h.editor.showsOutsideRun(rule.id), "nothing says that links may run the rule")

        h.editor.update(rule.id) { $0.allowExternalRun = false }
        h.expect(h.editor.state(rule.id).hasUnsavedChanges, "Save is not offered")
        h.expect(h.editor.showsOutsideRun(rule.id), "switched off by mistake, it cannot be switched on again before Save")
        h.expect(h.app.rules.first { $0.id == rule.id }?.allowExternalRun == true, "saved before Save")
        h.editor.save(rule.id); h.pump()
        let saved = h.app.rules.first { $0.id == rule.id }
        h.expect(saved?.allowExternalRun == false, "links may still run the rule")
        h.expect(saved?.actions == rule.actions && saved?.trigger == rule.trigger && saved?.enabled == true, "something else of the rule changed")
        h.expect(!h.editor.isWaiting(rule.id), "the user's own save waits for an approval")
        h.expect(!h.editor.showsOutsideRun(rule.id), "still said after Save")
    },
    Check(name: "outside run: the switch stays for a rule deleted elsewhere") { h in
        let rule = Rule(name: "Hide", trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.ctrl])), actions: [.hideFrontApp],
                        allowExternalRun: true)
        h.app.run(.upsertRule(rule: rule), quiet: true); h.pump()
        h.editor.update(rule.id) { $0.allowExternalRun = false }
        h.app.run(.deleteRule(id: rule.id), quiet: true); h.pump()
        h.expect(h.editor.state(rule.id) == .deletedElsewhere, "state \(h.editor.state(rule.id))")
        h.expect(h.editor.showsOutsideRun(rule.id), "gone with the saved rule, though the draft is still there")
    },
    Check(name: "outside run: the card with its switch is drawn for such a rule only") { h in
        let rule = Rule(name: "Hide", trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.ctrl])), actions: [.hideFrontApp],
                        allowExternalRun: true)
        h.app.run(.upsertRule(rule: rule), quiet: true)
        let plain = h.savedRule().id
        h.pump()
        let text = String(localized: "Links from other apps may run this rule.")
        @MainActor func says(_ id: UUID) -> Bool {
            let view = RuleDetailView(ruleID: id).environmentObject(h.app).environmentObject(h.editor).environmentObject(h.editor.apps)
            let window = FreeWindow(contentRect: NSRect(x: -9000, y: -9000, width: 820, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.orderFrontRegardless()
            defer { window.close() }
            h.pump(0.3)
            // The switch: its name is the sentence.
            return accessibilityElements(window).contains { ($0.accessibilityLabel?() ?? nil) == text }
        }
        h.expect(says(rule.id), "the card is not there")
        h.expect(!says(plain), "the card is there for a rule links may not run")
    },
    Check(name: "outside run: the page Keys says it for the key's own rule") { h in
        let model = h.openKeyboard()
        let rightCommand: UInt32 = 0xE7
        model.selection = rightCommand
        h.expect(!model.notes.contains(.linksMayRun), "said for a key as usual")
        var rule = Rule(name: "Lang", trigger: .modifierTap(key: .rightCommand), actions: [.hideFrontApp], allowExternalRun: true)
        h.app.run(.upsertRule(rule: rule), quiet: true); h.pump()
        h.expect(model.notes.contains(.linksMayRun), "not said: \(model.notes)")
        rule.allowExternalRun = false
        h.app.run(.upsertRule(rule: rule), quiet: true); h.pump()
        h.expect(model.choice == .action && !model.notes.contains(.linksMayRun), "still said of a rule that links may not run")
        model.close()
    }
]
