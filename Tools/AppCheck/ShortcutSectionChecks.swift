import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The section Keyboard Shortcuts of the main window (#180, ADR-0064): the ways in, when its model is alive, the way to a rule, ⌘F
/// and what it says when it shows nothing. No check presses a macOS row's button: that would open System Settings.
private func spokenValue(_ element: AnyObject) -> String? {
    (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
}

private extension Harness {
    var shortcuts: ShortcutsModel { app.shortcuts }

    func openShortcuts() {
        app.mainWindow.windowOpened()
        app.mainWindow.showShortcuts()
    }

    /// What VoiceOver can read in the window.
    func says(_ text: String, in window: NSWindow) -> Bool {
        accessibilityElements(window).contains {
            ($0.accessibilityLabel?() ?? nil) == text || spokenValue($0) == text
        }
    }

    func buttons(_ label: String, value: String? = nil, in window: NSWindow) -> [AnyObject] {
        accessibilityElements(window).filter {
            ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil) == label
                && (value == nil || spokenValue($0) == value)
        }
    }

    func key(_ name: String, _ key: String) -> (id: UUID, actionID: UUID?) {
        let made = savedRule(trigger: .keyboardShortcut(combo: KeyCombo(key: key, modifiers: [.ctrl, .opt])))
        editor.update(made.id) { $0.name = name }
        editor.save(made.id)
        return made
    }
}

let shortcutSectionChecks: [Check] = [
    Check(name: "shortcuts section: every way in leads to it, with the window closed and open") { h in
        let window = h.app.mainWindow
        @MainActor func check(_ name: String, _ go: () -> Void) {
            window.showOverview()
            go()
            h.expect(window.section == .shortcuts, "\(name): in \(window.section)")
        }
        for open in [false, true] {
            if open { window.windowOpened() }
            check("sidebar") { window.choose(.shortcuts) }
            check("tile of Overview") {
                guard let destination = OverviewTile.shortcuts.destination else { return h.expect(false, "no destination") }
                window.follow(destination)
            }
            check("function") { window.showShortcuts() }
            h.expect(h.shortcuts.isOpen == open && h.shortcuts.rows.isEmpty != open, "open \(open): \(h.shortcuts.rows.count) rows")
        }
        let menu = h.hosted(KeyboardSection(), CGSize(width: 300, height: 320))
        defer { h.drop(menu) }
        check("menu row") { h.push("Keyboard Shortcuts…", in: menu, prefix: true) }
        window.windowClosed()
    },
    Check(name: "shortcuts section: open and closed follow the section and the window") { h in
        let window = h.app.mainWindow
        let model = h.shortcuts
        h.fake.symbolicHotKeys = nil
        let rule = h.key("Mine", "j").id
        window.showShortcuts()
        h.expect(window.section == .shortcuts && model.rows.isEmpty && h.fake.shortcutReads == 0, "read with the window closed")
        h.expect(!h.editor.apps.isScanning, "the installed apps were asked for with the window closed")
        window.windowOpened()
        h.expect(h.fake.shortcutReads == 1 && model.rows.contains { $0.id == .rule(rule) }, "not read as the window opened")
        h.expect(h.editor.apps.isScanning, "the installed apps were not asked for")
        var other = 0
        for (what, leave) in [("another section", { window.choose(.rules) }), ("closing", { window.windowClosed() })] {
            window.windowOpened()
            window.showShortcuts()
            model.query = "Mine"
            model.filter = .dexterity
            h.expect(!model.visible.isEmpty, "\(what): nothing shown, so nothing is checked")
            leave()
            h.expect(model.rows.isEmpty && model.visible.isEmpty && model.query.isEmpty && model.filter == .all,
                     "\(what): rows, search or filter kept")
            let reads = h.fake.shortcutReads
            other += 1
            h.app.run(.setRuleEnabled(id: rule, enabled: other % 2 == 0))
            h.app.run(.saveSnippet(snippet: Snippet(name: "S\(other)", abbreviation: ";s\(other)", text: "text"), basedOn: nil),
                      quiet: true)
            h.pump(0.2)
            window.windowActivityChanged(active: true)
            h.expect(h.fake.shortcutReads == reads && model.rows.isEmpty, "\(what): read while closed")
        }
        window.windowOpened()
        window.showShortcuts()
        h.expect(!model.rows.isEmpty, "not read again")
        window.windowClosed()
    },
    Check(name: "shortcuts section: coming to the front reads again, and so does a change of the rules") { h in
        let window = h.app.mainWindow
        let model = h.shortcuts
        h.fake.symbolicHotKeys = nil
        h.openShortcuts()
        func spotlight() -> Bool? { model.rows.first { $0.id == .system(64) }?.isOn }
        h.expect(spotlight() == true, "Spotlight's shortcut is not listed as on")
        h.fake.symbolicHotKeys = .dictionary(["64": .dictionary(["enabled": .number(0)])])
        let reads = h.fake.shortcutReads
        window.windowActivityChanged(active: false)
        h.pump(0.3)
        h.expect(h.fake.shortcutReads == reads && spotlight() == true, "read while in the back, or without being asked")
        window.windowActivityChanged(active: true)
        h.expect(h.fake.shortcutReads == reads + 1 && spotlight() == false, "not read as it came to the front")
        let rule = h.key("Mine", "j").id
        h.expect(model.rows.contains { $0.id == .rule(rule) && model.isKeys($0) }, "a new rule is not listed with a key cap")
        h.editor.update(rule) { $0.setTrigger(.doublePress("command")) }
        h.editor.save(rule)
        h.expect(model.rows.contains { $0.id == .rule(rule) && !model.isKeys($0) }, "words are drawn as a key cap")
        window.windowClosed()
    },
    Check(name: "shortcuts section: to a rule, past a search and a chip that would hide it, and with unsaved changes") { h in
        let window = h.app.mainWindow
        let editor = h.editor
        let first = h.key("First", "j").id
        let second = h.key("Second", "k").id
        editor.update(first) { $0.name = "Changed, not saved" }
        for hide in [{ editor.search = "nothing like this" }, { editor.filter = .trackpad }] {
            window.showRules()
            editor.selection = first
            hide()
            h.openShortcuts()
            h.shortcuts.select(rule: second)
            h.expect(window.section == .rules && editor.selection == second, "not at the rule")
            h.expect(editor.visibleRows(editor.session.rows).contains { $0.id == second }, "the list hides the rule")
            h.expect(editor.draft(first)?.name == "Changed, not saved" && editor.state(first) != .clean, "the draft was lost")
        }
        // A search that shows it stays.
        editor.search = "Second"
        h.openShortcuts()
        h.shortcuts.select(rule: second)
        h.expect(editor.search == "Second", "a search that shows the rule was cleared")
        window.windowClosed()
    },
    Check(name: "shortcuts section: the button of a row leads to its rule, in sight in the list") { h in
        // Far enough down that the list has to scroll.
        for index in 0..<30 { _ = h.key("Filler \(index)", "j") }
        let last = h.key("Last of all", "k").id
        h.editor.selection = nil
        h.openShortcuts()
        h.shortcuts.query = "Last of all"
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        let button = h.buttons("Show in Rules", value: "Last of all", in: window).first
        h.expect(button != nil, "no button to the rule")
        _ = button?.accessibilityPerformPress?()
        h.pump(1)
        h.expect(h.app.mainWindow.section == .rules && h.editor.selection == last, "not at the rule")
        let row = accessibilityElements(window).first {
            ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil)?.hasPrefix("Last of all") == true
        }
        let frame = row?.accessibilityFrame?() ?? .zero
        h.expect(!frame.isEmpty && window.frame.contains(frame), "the rule is not in sight: \(frame) in \(window.frame)")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "shortcuts section: the arrow keys, Home and End move through the rows and Return leads to the rule") { h in
        h.fake.symbolicHotKeys = nil
        _ = h.key("Alpha", "j")
        _ = h.key("Beta", "k")
        h.openShortcuts()
        let own = h.shortcuts.visible.compactMap { row -> UUID? in
            if case .rule(let id) = row.id { return id }
            return nil
        }
        h.expect(own.count >= 3, "not three rules: nothing is checked")
        guard own.count >= 3, let last = own.last else { return }
        for (keys, expected, what) in [([(115, "\u{F729}")], own[0], "Home"),
                                       ([(115, "\u{F729}"), (125, "\u{F701}")], own[1], "Home, down"),
                                       ([(115, "\u{F729}"), (125, "\u{F701}"), (126, "\u{F700}")], own[0], "up"),
                                       ([(119, "\u{F72B}")], last, "End"),
                                       ([], own[0], "The keyboard coming to the list")] as [([(Int, String)], UUID, String)] {
            h.app.mainWindow.showShortcuts()
            // Only rules: Return on a row of macOS would open System Settings.
            h.shortcuts.filter = .dexterity
            // A new window, so that nothing is marked from before.
            let window = h.mainWindowHosted()
            h.keyboardToList(in: window)
            for (code, characters) in keys { h.key(UInt16(code), characters, in: window) }
            h.expect(h.app.mainWindow.section == .shortcuts, "\(what): a move left the section")
            h.key(36, "\r", in: window)
            h.expect(h.app.mainWindow.section == .rules && h.editor.selection == expected, "\(what) and Return chose another rule, or none")
            h.editor.selection = nil
            h.drop(window)
        }
        h.app.mainWindow.windowClosed()
    },
    Check(name: "shortcuts section: End brings the last row in sight") { h in
        h.fake.symbolicHotKeys = nil
        for index in 0..<30 { _ = h.key("Filler \(index)", "j") }
        h.openShortcuts()
        guard let last = h.shortcuts.visible.last else { return h.expect(false, "no rows") }
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        @MainActor func inSight() -> Bool {
            accessibilityElements(window).contains {
                guard ($0.accessibilityRole?() ?? nil) == .button, spokenValue($0) == last.name else { return false }
                let frame = $0.accessibilityFrame?() ?? .zero
                return !frame.isEmpty && window.frame.contains(frame)
            }
        }
        h.expect(!inSight(), "the last row is in sight from the start: nothing is checked")
        h.keyboardToList(in: window)
        h.key(119, "\u{F72B}", in: window)
        h.pump(0.6)
        h.expect(inSight(), "the list did not go to its last row")
        // The first row is marked and the list is scrolled away from it: coming from the search brings it back in sight.
        h.key(115, "\u{F729}", in: window)
        h.pump(0.6)
        @MainActor func scrollViews(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        for view in window.contentView.map(scrollViews) ?? [] {
            view.documentView?.scroll(NSPoint(x: 0, y: view.documentView?.isFlipped == false ? 0 : 1_000_000))
        }
        h.pump(0.6)
        h.expect(inSight(), "not scrolled away: nothing is checked")
        h.keyboardToList(in: window)
        h.pump(0.6)
        h.expect(!inSight(), "the marked row is not in sight: the list is still at its end")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "shortcuts section: ⌘F goes to the search of the section on screen only") { h in
        h.openShortcuts()
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        h.command("f", code: 3, in: window)
        h.expect(h.searching(window) == "Search by name, key or app", "⌘F: the keyboard is in \(h.searching(window) ?? "no field")")
        h.app.mainWindow.showRules()
        h.pump(0.6)
        h.command("f", code: 3, in: window)
        h.expect(h.searching(window) == "Search", "⌘F in Rules: the keyboard is in \(h.searching(window) ?? "no field")")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "shortcuts section: nothing found and no conflicts say different things") { h in
        h.fake.symbolicHotKeys = nil
        h.openShortcuts()
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        let model = h.shortcuts
        h.expect(!model.rows.isEmpty && model.conflictCount == 0, "nothing to show, or a conflict: nothing is checked")
        model.query = "nothing like this"
        h.pump(0.4)
        h.expect(h.says("No Shortcuts", in: window) && !h.says("No Conflicts", in: window), "nothing found is not said")
        model.filter = .dexterity
        h.pump(0.4)
        h.push("Show All Shortcuts", in: window)
        h.expect(model.query.isEmpty && model.filter == .all && !model.visible.isEmpty, "not everything again")
        model.filter = .conflicts
        h.pump(0.4)
        h.expect(h.says("No Conflicts", in: window) && !h.says("No Shortcuts", in: window), "no conflicts is not said")
        h.expect(h.buttons("Show All Shortcuts", in: window).isEmpty, "a button to show all under no conflicts")
        h.app.mainWindow.windowClosed()
    }
]
