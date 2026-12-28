import AppKit
import DexterityCore
import DexterityEngine

/// The main window (#180): its sections, the list's search and chips through the real model, what leaving Rules ends, and the
/// appearance setting in a defaults domain of its own.
let mainWindowChecks: [Check] = [
    Check(name: "window: the sections, their order, groups and where each one is") { h in
        let window = h.app.mainWindow
        h.expect(window.sections == [.rules, .trackpad, .keyboard, .snippets, .shortcuts, .system, .general, .permissions],
                 "sections: \(window.sections)")
        h.expect(window.sections.map(\.group) == [.top, .input, .input, .input, .input, .mac, .dexterity, .dexterity], "groups")
        h.expect(window.section == .rules, "the window does not begin with Rules")
        let expected: [MainSection: MainSection.Destination] = [
            .keyboard: .window(KeyboardWindow.id), .snippets: .window(SnippetsWindow.id), .shortcuts: .window(ShortcutsWindow.id),
            .trackpad: .settings(.gestures), .system: .settings(.system), .general: .settings(.general),
            .permissions: .settings(.permissions)
        ]
        for (section, destination) in expected {
            h.expect(window.choose(section) == destination, "\(section) does not open its old place")
            h.expect(window.section == .rules, "\(section) took the window")
        }
        h.expect(window.choose(.rules) == nil, "Rules is not in the window")
        h.expect(MainWindow.minimumSize.width <= 960 && MainWindow.minimumSize.height <= 560, "too large for a MacBook Air")
        h.expect(Set(MainSection.allCases.map(\.title)).count == MainSection.allCases.count, "two sections with one name")
    },
    Check(name: "window: the search and the chips leave the right rules, and the selected one stays") { h in
        let trackpad = h.savedRule(trigger: .trackpadTap(fingers: 4)).id
        let keys = h.savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [.ctrl]))).id
        let typed = h.savedRule(trigger: .typed(";pause")).id
        h.editor.update(keys) { $0.name = "Zebra crossing" }
        h.editor.save(keys)
        // The starting rules of a first launch are in the list too.
        @MainActor func shown() -> [UUID] { h.editor.visibleRows(h.editor.session.rows).map(\.id) }
        @MainActor func only(_ kind: RuleFilter) -> Bool {
            h.editor.visibleRows(h.editor.session.rows).allSatisfy { RuleFilter.kind(of: $0.draft.trigger) == kind }
        }
        h.editor.selection = trackpad
        h.editor.filter = .trackpad
        h.expect(shown().contains(trackpad) && only(.trackpad), "Trackpad shows other rules")
        h.editor.filter = .keyboard
        h.expect(shown().contains(keys) && !shown().contains(trackpad) && only(.keyboard), "Keyboard shows other rules")
        h.expect(h.editor.selection == trackpad && h.editor.draft(trackpad) != nil, "the hidden selection was lost")
        h.editor.filter = .others
        h.expect(shown() == [typed], "Others shows \(shown().count)")
        h.editor.filter = .all
        h.editor.search = "zebra CROSS"
        h.expect(shown() == [keys], "the name was not found")
        h.editor.search = ";pause"
        h.expect(shown() == [typed], "the sentence was not found")
        // A change of the draft is searched as it is now.
        h.editor.update(trackpad) { $0.scope = .onlyIn; $0.apps = ["com.example.painter"] }
        h.editor.search = "painter"
        h.expect(shown() == [trackpad], "the app was not found")
        h.editor.search = "nothing like this"
        h.expect(shown().isEmpty, "something was found")
    },
    Check(name: "window: a new rule, a copy and a ready-made rule clear the search and the chip") { h in
        let first = h.savedRule().id
        // A ready-made rule that is missing from the list.
        let readyMade = Set(RuleFile.readyMadeRules(missingFrom: []).map(\.fingerprint))
        if h.editor.readyMadeRules.isEmpty, let present = h.app.rules.first(where: { readyMade.contains($0.fingerprint) }) {
            h.editor.delete(present.id)
        }
        h.expect(!h.editor.readyMadeRules.isEmpty, "no ready-made rule is missing")
        let makes: [@MainActor () -> Void] = [
            { h.editor.newRule() }, { h.editor.duplicate(first) },
            { if let ready = h.editor.readyMadeRules.first { h.editor.addReadyMade(ready) } }
        ]
        for make in makes {
            h.editor.search = "zzz"
            h.editor.filter = .trackpad
            let before = h.editor.session.rows.count
            make()
            h.expect(h.editor.session.rows.count == before + 1, "no rule was made")
            h.expect(h.editor.search.isEmpty && h.editor.filter == .all, "the new rule is hidden")
        }
    },
    Check(name: "window: after deleting, the next rule that the list shows is chosen") { h in
        let first = h.savedRule(trigger: .trackpadTap(fingers: 3)).id
        _ = h.savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.ctrl])))
        let third = h.savedRule(trigger: .trackpadTap(fingers: 4)).id
        h.editor.filter = .trackpad
        h.editor.selection = first
        h.editor.delete(first)
        h.expect(h.editor.selection == third, "a hidden rule was chosen")
    },
    Check(name: "window: leaving Rules ends a recording") { h in
        let window = MainWindowModel(app: h.app, ready: [.rules, .system])
        let rule = h.savedRule().id
        h.editor.startRecording(.trigger(ruleID: rule))
        h.expect(h.engineRecording, "nothing records")
        _ = window.choose(.general)
        h.expect(h.engineRecording, "a section of another window ended the recording")
        h.expect(window.choose(.system) == nil && window.section == .system, "System was not chosen")
        h.expect(!h.engineRecording && h.editor.recording == nil, "the recording went on")
    },
    Check(name: "appearance: stored, applied, and Auto removes it") { h in
        let suite = "app.dexterity.appcheck.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return h.expect(false, "no defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        var applied: [NSAppearance.Name?] = []
        let model = AppearanceModel(defaults: defaults) { applied.append($0?.name) }
        h.expect(model.choice == .auto && applied == [nil], "the start is not Auto")
        model.choose(.dark)
        h.expect(applied.last == .darkAqua && defaults.string(forKey: "appearance") == "dark", "dark was not kept")
        let again = AppearanceModel(defaults: defaults) { applied.append($0?.name) }
        h.expect(again.choice == .dark && applied.last == .darkAqua, "dark was not read at launch")
        again.choose(.light)
        h.expect(applied.last == .aqua, "light was not applied")
        again.choose(.auto)
        h.expect(applied.last == .some(nil) && defaults.string(forKey: "appearance") == nil, "Auto stayed stored")
    }
]
