import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The main window (#180): its sections, the list's search and chips through the real model, what leaving Rules ends, and the
/// appearance setting in a defaults domain of its own.
let mainWindowChecks: [Check] = [
    Check(name: "window: the sections, their order, groups and where each one is") { h in
        let window = h.app.mainWindow
        h.expect(MainSection.allCases == [.overview, .rules, .trackpad, .keyboard, .mouse, .snippets, .shortcuts, .windows, .system, .general, .permissions],
                 "sections: \(MainSection.allCases)")
        h.expect(MainSection.allCases.map(\.group) == [.top, .top, .input, .input, .input, .input, .input, .mac, .mac, .dexterity, .dexterity], "groups")
        h.expect(window.section == .overview, "the window does not begin with Overview")
        for section in [MainSection.rules, .trackpad, .keyboard, .mouse, .snippets, .shortcuts, .windows, .mouse, .system, .general, .permissions, .overview, .rules] {
            window.choose(section)
            h.expect(window.section == section, "\(section) is not in the window")
        }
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
    Check(name: "window: the arrow keys stay in the list, and with nothing chosen begin at its ends") { h in
        let items: [RuleListItem] = [.waitingList, .rule(UUID()), .rule(UUID())]
        h.expect(RuleListItem.next(from: nil, down: true, in: items) == items[0], "down does not begin at the top")
        h.expect(RuleListItem.next(from: nil, down: false, in: items) == items[2], "up does not begin at the end")
        h.expect(RuleListItem.next(from: .rule(UUID()), down: true, in: items) == items[0], "a hidden rule was counted from")
        h.expect(RuleListItem.next(from: items[0], down: true, in: items) == items[1], "down")
        h.expect(RuleListItem.next(from: items[2], down: true, in: items) == items[2], "past the end")
        h.expect(RuleListItem.next(from: items[0], down: false, in: items) == items[0], "past the top")
        h.expect(RuleListItem.next(from: nil, down: true, in: []) == nil, "something in an empty list")
    },
    Check(name: "window: a row that no longer fits wraps and keeps its fields") { h in
        let made = MadeViews()
        @MainActor func row(_ width: CGFloat) -> some View {
            LookWrappingRow(spacing: 10, lineSpacing: 6) {
                Color.clear.frame(width: 100, height: 20)
                CountedField(made: made).frame(width: 100, height: 20)
                Color.clear.frame(width: 40, height: 20)
            }
            .frame(width: width)
        }
        let host = NSHostingView(rootView: row(300))
        // Never ordered in: AppKit views are made only for a view that lies in a window.
        let place = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 60), styleMask: [.borderless],
                             backing: .buffered, defer: false)
        place.contentView = host
        defer { place.contentView = nil }
        @MainActor func settle() {
            host.layoutSubtreeIfNeeded()
            h.pump(0.05)
        }
        settle()
        h.expect(host.fittingSize.height == 20, "one line is \(host.fittingSize.height) high")
        host.rootView = row(200)
        settle()
        h.expect(host.fittingSize.height == 46, "two lines are \(host.fittingSize.height) high")
        host.rootView = row(300)
        settle()
        h.expect(host.fittingSize.height == 20, "it did not go back to one line")
        h.expect(made.count == 1, "the field was made \(made.count) times")
    },
    Check(name: "window: leaving Rules ends a recording") { h in
        let window = h.app.mainWindow
        window.showRules()
        let rule = h.savedRule().id
        h.editor.startRecording(.trigger(ruleID: rule))
        h.expect(h.engineRecording, "nothing records")
        window.choose(.rules)
        h.expect(h.engineRecording, "choosing the section Rules again ended the recording")
        window.choose(.system)
        h.expect(window.section == .system, "System was not chosen")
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

/// Counts the AppKit views made for a field: a second one means that the first lost its focus.
@MainActor
private final class MadeViews {
    var count = 0
}

private struct CountedField: NSViewRepresentable {
    let made: MadeViews

    func makeNSView(context: Context) -> NSTextField {
        made.count += 1
        return NSTextField()
    }

    func updateNSView(_ view: NSTextField, context: Context) {}
}
