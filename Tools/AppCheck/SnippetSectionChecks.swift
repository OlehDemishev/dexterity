import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The section Snippets of the main window (#180, ADR-0064): the ways in, when its models are alive, its shortcuts, what is in
/// sight in the smallest window, and its list.
extension Harness {
    /// A view in a window that is see-through and far off screen, as accessibility sees it.
    func hosted(_ view: some View, _ wanted: CGSize? = nil) -> FreeWindow {
        let size = wanted ?? MainWindow.minimumSize
        let window = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: view
            .environmentObject(app).environmentObject(editor).environmentObject(editor.apps)
            .environmentObject(UpdaterModel())
            .frame(width: size.width, height: size.height, alignment: .top))
        window.orderBack(nil)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        pump(0.6)
        return window
    }

    func mainWindowHosted() -> FreeWindow { hosted(MainWindow(window: app.mainWindow)) }

    func drop(_ window: FreeWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.orderOut(nil)
        window.contentView = nil
    }

    /// A button, or a row, by what VoiceOver calls it.
    func element(_ label: String, in window: NSWindow, prefix: Bool = false) -> AnyObject? {
        accessibilityElements(window).first {
            guard ($0.accessibilityRole?() ?? nil) == .button, let found = ($0.accessibilityLabel?() ?? nil) else { return false }
            return prefix ? found.hasPrefix(label) : found == label
        }
    }

    func push(_ label: String, in window: NSWindow, prefix: Bool = false) {
        let found = element(label, in: window, prefix: prefix)
        expect(found != nil, "no button \(label)")
        _ = found?.accessibilityPerformPress?()
        pump(0.4)
    }

    /// ⌘ and a letter, as the window gets it from the keyboard.
    func command(_ letter: String, code: UInt16, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: letter,
                                           charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code) else { return }
        _ = window.performKeyEquivalent(with: event)
        pump(0.4)
    }

    /// A key without modifiers, sent to what has the keyboard.
    func key(_ code: UInt16, _ characters: String, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        window.sendEvent(event)
        pump(0.4)
    }

    func deleteKey(in window: NSWindow) { key(51, "\u{7F}", in: window) }

    /// The text of the field that has the keyboard, by its placeholder.
    func searching(_ window: NSWindow) -> String? {
        ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.placeholderString
    }

    /// The keyboard goes to the list the way a user brings it there: ⌘F, then the down arrow. Which view has it in a new window
    /// depends on the macOS version: in macOS 15 it is the first section in the sidebar, in macOS 27 the list.
    func keyboardToList(in window: NSWindow) {
        command("f", code: 3, in: window)
        expect(searching(window) != nil, "⌘F: the keyboard is not in the search")
        key(125, "\u{F701}", in: window)
        expect(searching(window) == nil, "the down arrow: the keyboard is still in the search")
    }

    /// Open on the section Snippets with two snippets, A and B.
    func openSnippets() -> (first: Snippet, second: Snippet) {
        app.mainWindow.windowOpened()
        app.mainWindow.showSnippets()
        return (makeSnippet("A", ";aa", "one"), makeSnippet("B", ";bb", "two"))
    }
}

/// What a way in leads to, from a closed section, from the open one, and with a draft that has changes.
@MainActor private func checkWay(_ h: Harness, _ name: String, reviews: Bool, _ go: () -> Void) {
    let window = h.app.mainWindow
    let model = h.snippetsModel
    // Closed: another section is chosen.
    window.showOverview()
    h.expect(model.list.snippets.isEmpty, "\(name): the section was not closed")
    go()
    h.expect(window.section == .snippets, "\(name), closed: in \(window.section)")
    h.expect(!model.list.snippets.isEmpty, "\(name), closed: the list was not read")
    if reviews { h.expect(model.selection == .waiting, "\(name), closed: \(String(describing: model.selection))") }
    // Open already.
    model.discard()
    go()
    h.expect(window.section == .snippets, "\(name), open: in \(window.section)")
    if reviews { h.expect(model.selection == .waiting, "\(name), open: \(String(describing: model.selection))") }
    // With changes that are not saved: kept, and asked about where the way would leave them.
    model.discard()
    model.newSnippet()
    model.draft?.text = "typed and not saved"
    window.showOverview()
    go()
    h.expect(window.section == .snippets && model.draft?.text == "typed and not saved", "\(name), changed: the draft was lost")
    h.expect(model.pendingSelection == (reviews ? .waiting : nil), "\(name), changed: \(String(describing: model.pendingSelection))")
    model.pendingSelection = nil
    model.discard()
}

let snippetSectionChecks: [Check] = [
    Check(name: "snippets section: every way in leads to it, closed, open and with a changed draft") { h in
        let window = h.app.mainWindow
        window.windowOpened()
        window.showSnippets()
        h.writeOutside([Snippet(name: "Out", abbreviation: ";o", text: "from outside")])
        checkWay(h, "sidebar", reviews: false) { window.choose(.snippets) }
        checkWay(h, "tile of Overview", reviews: false) {
            guard let destination = OverviewTile.snippets.destination else { return }
            window.follow(destination)
        }
        checkWay(h, "warning", reviews: true) {
            var opened: [String] = []
            let content = MenuWarning.list(model: h.app, updater: UpdaterModel())
                .first { if case .waitingSnippets = $0 { return true } else { return false } }?.content(model: h.app)
            h.expect(content?.link != nil, "no warning about the waiting snippet")
            content?.link?.follow { opened.append($0) }
            h.expect(opened == [MainWindow.id], "opens \(opened)")
        }
        let menu = h.hosted(KeyboardSection(), CGSize(width: 300, height: 320))
        defer { h.drop(menu) }
        checkWay(h, "menu row", reviews: false) { h.push("Snippets…", in: menu, prefix: true) }
        let now = h.hosted(NowSection(), CGSize(width: 320, height: 600))
        defer { h.drop(now) }
        checkWay(h, "foot of the menu", reviews: false) { h.push("Snippets…", in: now) }
        window.windowClosed()
    },
    Check(name: "snippets section: a warning reviewed before the window opens still asks and lands on the waiting list") { h in
        let window = h.app.mainWindow
        window.windowOpened()
        window.showSnippets()
        h.writeOutside([Snippet(name: "Out", abbreviation: ";o", text: "from outside")])
        h.snippetsModel.newSnippet()
        h.snippetsModel.draft?.text = "typed"
        window.windowClosed()
        window.showSnippets(review: true)
        let shown = h.mainWindowHosted()
        defer { h.drop(shown) }
        window.windowOpened()
        h.pump(0.6)
        h.expect(shown.attachedSheet != nil, "no question")
        h.snippetsModel.leave(saving: false)
        h.pump(0.4)
        h.expect(h.snippetsModel.selection == .waiting, "\(String(describing: h.snippetsModel.selection))")
        window.windowClosed()
    },
    Check(name: "snippets section: open and closed follow the section and the window") { h in
        let window = h.app.mainWindow
        let model = h.snippetsModel
        h.writeOutside([Snippet(name: "A", abbreviation: ";aa", text: "one")])
        window.showSnippets()
        h.expect(window.section == .snippets && model.list.snippets.isEmpty, "read with the window closed")
        h.expect(!h.editor.apps.isScanning, "the installed apps were asked for with the window closed")
        window.windowOpened()
        h.expect(model.list.snippets.count == 1, "not read as the window opened")
        h.expect(h.editor.apps.isScanning, "the installed apps were not asked for")
        h.makeSnippet("B", ";bb", "two")
        for (what, leave) in [("another section", { window.choose(.rules) }), ("closing", { window.windowClosed() })] {
            if !model.list.snippets.isEmpty { model.discard() }
            h.app.snippetImport.load(h.temporaryFile("in.csv", "N,;nn,hello\n"))
            model.query = "a"
            leave()
            h.expect(model.list.snippets.isEmpty && model.rows.isEmpty && model.query.isEmpty, "\(what): texts kept")
            h.expect(!h.app.snippetImport.isPresented && !h.app.snippetImport.isWorking, "\(what): the import goes on")
            h.pump(0.3)
            h.expect(h.app.snippetImport.preview == nil, "\(what): a late result of the import came back")
            // Not open: a change of the file is not read.
            h.writeOutside([Snippet(name: "A", abbreviation: ";aa", text: "one")])
            h.expect(model.list.snippets.isEmpty, "\(what): read while closed")
            window.windowOpened()
            window.showSnippets()
            h.expect(model.list.snippets.count == 1, "\(what): not read again")
        }
        model.newSnippet()
        model.draft?.text = "unsaved"
        window.choose(.overview)
        h.expect(model.draft?.text == "unsaved" && model.pendingSelection == nil, "the draft was lost, or asked about on leaving")
        window.choose(.snippets)
        h.expect(model.draft?.text == "unsaved" && model.selection == .draft, "the draft is not there on coming back")
        window.windowClosed()
        h.expect(model.draft?.text == "unsaved", "closing lost the draft")
    },
    Check(name: "snippets section: a question or a sheet does not stay over another section") { h in
        let (first, _) = h.openSnippets()
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        let model = h.snippetsModel
        let asks: [(String, () -> Void)] = [
            ("delete", { model.pendingDelete = first.id }),
            ("unsaved changes", {
                model.request(.snippet(first.id))
                model.draft?.text = "changed"
                model.newSnippet()
            }),
            ("import", { h.app.snippetImport.load(h.temporaryFile("in.csv", "N,;nn,hello\n")) })
        ]
        for (what, ask) in asks {
            h.app.mainWindow.showSnippets()
            h.pump(0.4)
            ask()
            h.pump(0.8)
            h.expect(window.attachedSheet != nil, "\(what): nothing is up, so nothing is checked")
            window.attachedSheet?.alphaValue = 0
            h.app.mainWindow.showRules()
            h.pump(1)
            h.expect(window.attachedSheet == nil, "\(what): it stayed over the section Rules")
            // Still asked for, it would come up again with the section.
            h.expect(model.pendingDelete == nil && model.pendingSelection == nil && !h.app.snippetImport.isPresented, "\(what): still asked for")
            model.discard()
        }
        h.app.mainWindow.windowClosed()
    },
    Check(name: "snippets section: ⌘N, ⌘F and ⌘S act on the section that is on screen only") { h in
        _ = h.openSnippets()
        let model = h.snippetsModel
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        @MainActor func searching() -> String? {
            ((window.firstResponder as? NSTextView)?.delegate as? NSTextField)?.placeholderString
        }
        model.discard()
        let rules = h.editor.session.rows.count
        h.command("n", code: 45, in: window)
        h.expect(model.selection == .draft, "⌘N made no snippet: \(String(describing: model.selection))")
        h.expect(h.editor.session.rows.count == rules, "⌘N made a rule too")
        h.command("f", code: 3, in: window)
        h.expect(searching() == "Search snippets", "⌘F: the keyboard is in \(searching() ?? "no field")")
        model.draft?.abbreviation = ";cc"
        model.draft?.text = "three"
        h.pump(0.3)
        h.command("s", code: 1, in: window)
        h.expect(h.savedSnippets().count == 3, "⌘S did not save")
        model.draft?.text = "unsaved"
        h.app.mainWindow.showRules()
        h.pump(0.6)
        h.expect(model.draft?.text == "unsaved" && model.canSave, "no draft to save, so nothing is checked")
        h.command("s", code: 1, in: window)
        h.expect(!h.savedSnippets().contains { $0.text == "unsaved" }, "⌘S in Rules saved the snippet")
        model.discard()
        h.command("n", code: 45, in: window)
        h.expect(h.editor.session.rows.count == rules + 1, "⌘N made no rule in Rules")
        h.expect(model.selection == nil && model.draft == nil, "⌘N in Rules reached the snippets")
        h.command("f", code: 3, in: window)
        h.expect(searching() == "Search", "⌘F in Rules: the keyboard is in \(searching() ?? "no field")")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "snippets section: the Delete key asks only about a snippet the list shows") { h in
        let (first, _) = h.openSnippets()
        let model = h.snippetsModel
        model.discard()
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        h.push("A", in: window)
        h.expect(model.selection == .snippet(first.id), "A was not chosen")
        model.query = "B"
        h.pump(0.3)
        h.expect(model.rows.map(\.name) == ["B"], "A is still shown")
        h.deleteKey(in: window)
        h.expect(model.pendingDelete == nil, "asked about a hidden snippet")
        model.query = ""
        h.pump(0.3)
        h.deleteKey(in: window)
        h.expect(model.pendingDelete == first.id, "did not ask about the shown one: the list has no keyboard?")
        h.expect(h.savedSnippets().count == 2, "deleted without the answer")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "snippets section: the arrow keys, Home and End move through what the list shows") { h in
        let (first, second) = h.openSnippets()
        let model = h.snippetsModel
        h.writeOutside(h.savedSnippets() + [Snippet(name: "Out", abbreviation: ";o", text: "from outside")])
        model.discard()
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        h.push("A", in: window)
        @MainActor func after(_ code: UInt16, _ characters: String, _ expected: SnippetsModel.Selection, _ what: String) {
            h.key(code, characters, in: window)
            h.expect(model.selection == expected, "\(what): \(String(describing: model.selection))")
        }
        after(125, "\u{F701}", .snippet(second.id), "down")
        after(126, "\u{F700}", .snippet(first.id), "up")
        after(115, "\u{F729}", .waiting, "Home")
        after(125, "\u{F701}", .snippet(first.id), "down from the waiting row")
        model.query = "B"
        h.pump(0.3)
        after(119, "\u{F72B}", .snippet(second.id), "End")
        h.app.mainWindow.windowClosed()
    },
    Check(name: "sections with a list: the down arrow leads from the search to the list, and to nothing when it shows none") { h in
        let (first, second) = h.openSnippets()
        let model = h.snippetsModel
        model.discard()
        // B is chosen and the search hides it.
        model.request(.snippet(second.id))
        model.query = "A"
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        defer { h.app.mainWindow.windowClosed() }
        h.keyboardToList(in: window)
        h.expect(model.selection == .snippet(first.id), "snippets: not the first row: \(String(describing: model.selection))")
        model.query = ""
        h.pump(0.3)
        h.key(125, "\u{F701}", in: window)
        h.expect(model.selection == .snippet(second.id), "snippets: the list has no keyboard")
        h.keyboardToList(in: window)
        h.expect(model.selection == .snippet(second.id), "snippets: the chosen one was left")
        model.query = "nothing like this"
        h.pump(0.3)
        h.command("f", code: 3, in: window)
        h.key(125, "\u{F701}", in: window)
        h.expect(h.searching(window) != nil && model.selection == .snippet(second.id), "snippets: the keyboard went to an empty list")
        // The same in Rules, from a rule that the search hides.
        let editor = h.editor
        let rules = ["Alpha", "Beta"].map { name in
            let rule = h.savedRule().id
            editor.update(rule) { $0.name = name }
            editor.save(rule)
            return rule
        }
        h.app.mainWindow.showRules()
        editor.selection = rules[1]
        editor.search = "Alpha"
        h.pump(0.6)
        h.keyboardToList(in: window)
        h.expect(editor.selection == rules[0], "rules: not the first one shown")
        editor.search = ""
        h.pump(0.3)
        let shown = editor.visibleRows(editor.session.rows).map(\.id)
        guard let place = shown.firstIndex(of: rules[0]), place + 1 < shown.count else { return h.expect(false, "no rule below: nothing is checked") }
        h.key(125, "\u{F701}", in: window)
        h.expect(editor.selection == shown[place + 1], "rules: the list has no keyboard")
        h.keyboardToList(in: window)
        h.expect(editor.selection == shown[place + 1], "rules: the chosen one was left")
        editor.search = "nothing like this"
        h.pump(0.3)
        h.command("f", code: 3, in: window)
        h.key(125, "\u{F701}", in: window)
        h.expect(h.searching(window) != nil && editor.selection == shown[place + 1], "rules: the keyboard went to an empty list")
        // And in Keyboard Shortcuts.
        h.app.mainWindow.showShortcuts()
        h.app.shortcuts.query = "nothing like this"
        h.pump(0.6)
        h.command("f", code: 3, in: window)
        h.key(125, "\u{F701}", in: window)
        h.expect(h.searching(window) != nil, "shortcuts: the keyboard went to an empty list")
    },
    Check(name: "snippets section: in the smallest window Delete, Revert and Save are in sight") { h in
        h.app.mainWindow.windowOpened()
        h.app.mainWindow.showSnippets()
        h.makeSnippet("Short", ";ad", "advertisement")
        let long = h.makeSnippet("Signature for the letters to the landlord and to the tax office", ";sig", "one")
        let model = h.snippetsModel
        // Everything that takes room: a clash, many lines, two lists of apps, an unsaved change and a change from outside.
        model.draft?.abbreviation = ";a"
        model.draft?.text = String(repeating: "a line\n", count: 30) + "{clipboard}"
        model.draft?.onlyInApps = (1...6).map { "com.example.only\($0)" }
        model.draft?.exceptApps = (1...6).map { "com.example.not\($0)" }
        var changed = model.list.snippets
        if let index = changed.firstIndex(where: { $0.id == long.id }) { changed[index].text = "outside" }
        h.writeOutside(changed)
        h.expect(model.conflict == .changed, "no conflict")
        let window = h.mainWindowHosted()
        defer { h.drop(window) }
        for label in ["Delete…", "Revert", "Save"] {
            let buttons = accessibilityElements(window).filter {
                ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil) == label
            }
            let frame = buttons.first?.accessibilityFrame?() ?? .zero
            h.expect(!frame.isEmpty && window.frame.contains(frame), "\(label) is out of sight: \(frame) in \(window.frame)")
        }
        h.app.mainWindow.windowClosed()
    },
    Check(name: "snippets section: a key in the editor changes nothing the list is drawn by") { h in
        let (first, _) = h.openSnippets()
        let model = h.snippetsModel
        model.request(.snippet(first.id))
        let column = SnippetListColumn()
        let before = column.rows(of: model)
        model.draft?.text += "x"
        model.draft?.name += "y"
        model.draft?.abbreviation += "z"
        h.expect(column.rows(of: model) == before, "the list is drawn again for a key in the editor")
        model.query = "B"
        h.expect(column.rows(of: model) != before, "the list is not drawn again for a search")
        model.query = ""
        h.app.mainWindow.windowClosed()
    }
]
