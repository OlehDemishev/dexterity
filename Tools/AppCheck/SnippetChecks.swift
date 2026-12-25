import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// The Snippets window's models (#109) on the real AppModel: the draft against a file that changes under it, approving exactly what
/// was shown, and an import that saves nothing before it is confirmed. Temp folders only; no panel is shown, no key is posted.
extension Harness {
    var snippetsModel: SnippetsModel { app.snippets }

    private var snippetsURL: URL { fake.root.appendingPathComponent("snippets.json") }

    func savedSnippets() -> [Snippet] {
        guard case .snippets(let list) = app.engine.execute(.listSnippets, from: .ui) else { return [] }
        return list.snippets
    }

    /// Another program writes the file.
    func writeOutside(_ snippets: [Snippet]) {
        let data = (try? JSONEncoder().encode(SnippetFile(snippets: snippets))) ?? Data()
        try? data.write(to: snippetsURL)
        app.run(.reloadConfig, quiet: true)
        snippetsModel.statusChanged()
    }

    /// A snippet made the way the user makes one.
    @discardableResult
    func makeSnippet(_ name: String, _ abbreviation: String, _ text: String) -> Snippet {
        let model = snippetsModel
        model.newSnippet()
        model.draft?.name = name
        model.draft?.abbreviation = abbreviation
        model.draft?.text = text
        expect(model.save(), "the snippet did not save: \(model.failure ?? "") \(model.problem?.message ?? "")")
        return model.draft ?? Snippet(text: "")
    }

    func wait(for condition: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !condition(), Date() < end { pump(0.01) }
    }

    func temporaryFile(_ name: String, _ content: String) -> URL {
        let url = fake.root.appendingPathComponent(name)
        try? Data(content.utf8).write(to: url)
        return url
    }
}

/// Presents the real import sheet as the window does, in a window that is see-through and far off screen.
private struct SheetHost: View {
    @EnvironmentObject var importer: SnippetImportModel

    var body: some View {
        Color.clear.frame(width: 700, height: 700)
            .sheet(isPresented: Binding(get: { importer.isPresented }, set: { if !$0 { importer.cancel() } })) {
                SnippetImportSheet()
            }
    }
}

extension Harness {
    /// The sheet with a CSV file loaded, drawn; then `end`. A view that reads what `end` emptied takes the process down.
    func endTheDrawnSheet(_ end: (SnippetImportModel) -> Void) {
        let importer = app.snippetImport
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 700, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SheetHost().environmentObject(importer).environmentObject(snippetsModel).environmentObject(app))
        window.orderBack(nil)
        pump(0.2)
        importer.load(temporaryFile("sheet.csv", "Greeting,;hi,Hello there\n"))
        wait { !importer.isWorking }
        pump(0.6)
        expect(window.attachedSheet != nil, "the sheet is not there, so nothing was checked")
        window.attachedSheet?.alphaValue = 0
        end(importer)
        wait { !importer.isPresented }
        pump(0.6)
        window.contentView = nil
        window.close()
    }

    /// The list of the window, in a window that is see-through and far off screen.
    func drawSidebar(_ check: (NSTableView) -> Void) {
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 320, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SnippetSidebar().environmentObject(snippetsModel).environmentObject(app.snippetImport).environmentObject(app))
        window.orderBack(nil)
        pump(0.6)
        if let table = Self.table(in: window.contentView) {
            check(table)
        } else {
            expect(false, "the list is not there, so nothing was checked")
        }
        window.contentView = nil
        window.close()
    }

    private static func table(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }

    func menuModel(_ texts: [String], chosen: @escaping (String, TimeInterval) -> Void, dismissed: @escaping () -> Void = {}) -> SnippetMenuModel {
        let model = SnippetMenuModel(session: 1, entries: texts.map { SnippetMenuEntry(Snippet(name: $0, text: $0)) },
                                     choose: { _, id, stays in chosen(id, stays) }, dismiss: { _ in dismissed() })
        model.doubleClickTime = { 0.5 }
        return model
    }
}

let snippetChecks: [Check] = [
    Check(name: "snippets list: Cancel on the unsaved question puts the highlight back") { h in
        let model = h.snippetsModel
        model.open()
        let first = h.makeSnippet("A", ";aa", "one")
        let second = h.makeSnippet("B", ";bb", "two")
        model.request(.snippet(first.id))
        h.drawSidebar { table in
            let row = table.selectedRow
            model.draft?.text = "dirty"
            h.pump(0.2)
            table.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
            h.pump(0.3)
            h.expect(model.pendingSelection == .snippet(second.id), "no question")
            model.pendingSelection = nil
            h.pump(0.5)
            h.expect(table.selectedRow == row, "the list shows row \(table.selectedRow), the editor shows row \(row)")
        }
    },
    Check(name: "snippets import: Cancel on the drawn sheet") { h in
        h.endTheDrawnSheet { $0.cancel() }
        h.expect(h.savedSnippets().isEmpty, "saved")
    },
    Check(name: "snippets import: Import on the drawn sheet") { h in
        h.endTheDrawnSheet { $0.commit() }
        h.expect(h.savedSnippets().map(\.text) == ["Hello there"], "not imported")
    },
    Check(name: "snippets import: a failed import keeps the sheet open") { h in
        h.snippetsModel.open()
        h.makeSnippet("A", ";aa", "one")
        let importer = h.app.snippetImport
        importer.load(h.temporaryFile("in.csv", "N,;nn,hello\n"))
        h.wait { !importer.isWorking }
        // Changed on disk and not read yet: the engine refuses to write over it.
        try? Data("{\"snippets\":[]}".utf8).write(to: h.fake.root.appendingPathComponent("snippets.json"))
        importer.commit()
        h.pump(0.3)
        h.expect(importer.isPresented && importer.failure != nil && importer.preview != nil, "the sheet did not stay with the reason")
    },
    Check(name: "snippets: Keep Mine saves the user's text and approves nothing that came from outside") { h in
        h.snippetsModel.open()
        var other = h.makeSnippet("Address", ";addr", "mine")
        h.snippetsModel.draft?.text = "edited"
        other.text = "outside"
        h.writeOutside([other])
        h.snippetsModel.keepMine()
        h.expect(h.snippetsModel.save(), "did not save")
        h.expect(h.savedSnippets().map(\.text) == ["edited"], "the user's text is not in the file")
        h.expect(!h.snippetsModel.isDirty && h.snippetsModel.draft?.text == "edited", "the draft was lost")
        // The outside text was never approved: brought back, it waits.
        h.writeOutside([other])
        h.expect(h.snippetsModel.list.waiting.map(\.snippet.text) == ["outside"], "the outside text was approved unseen")
    },
    Check(name: "snippets: Save, then go keeps the draft when the save fails") { h in
        h.snippetsModel.open()
        let first = h.makeSnippet("A", ";aa", "one")
        h.makeSnippet("B", ";bb", "two")
        h.snippetsModel.draft?.text = "changed"
        h.snippetsModel.request(.snippet(first.id))
        try? Data("{\"snippets\":[]}".utf8).write(to: h.fake.root.appendingPathComponent("snippets.json"))
        h.snippetsModel.leave(saving: true)
        h.expect(h.snippetsModel.draft?.text == "changed", "the unsaved text was lost")
    },
    Check(name: "snippets: a switch that could not be saved goes back") { h in
        h.snippetsModel.open()
        let made = h.makeSnippet("A", ";aa", "one")
        h.snippetsModel.draft?.text = "not saved yet"
        // The folder cannot be written: the file is not saved, and nothing is read anew that would put the switch right.
        let folder = h.fake.root.path
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        h.snippetsModel.setEnabled(made.id, false)
        h.expect(h.snippetsModel.failure != nil, "no failure")
        h.expect(h.snippetsModel.draft?.enabled == true, "the switch shows what was not saved")
        h.expect(h.snippetsModel.draft?.text == "not saved yet" && h.snippetsModel.conflict == nil, "the draft was disturbed")
    },
    Check(name: "snippets: delete drops the draft, and the list's menu only asks") { h in
        h.snippetsModel.open()
        let made = h.makeSnippet("A", ";aa", "one")
        h.snippetsModel.pendingDelete = made.id
        h.expect(h.savedSnippets().count == 1, "deleted by asking")
        h.snippetsModel.delete(made.id)
        h.expect(h.snippetsModel.draft == nil && h.savedSnippets().isEmpty && h.snippetsModel.rows.isEmpty, "the draft or the row stayed")
    },
    Check(name: "snippets: the list follows the search and the file") { h in
        h.snippetsModel.open()
        h.makeSnippet("Address", ";addr", "Café Street")
        h.snippetsModel.query = "cafe"
        h.expect(h.snippetsModel.rows.map(\.name) == ["Address"], "not found")
        h.makeSnippet("Other", ";oo", "cafe too")
        h.expect(h.snippetsModel.rows.map(\.name) == ["Address", "Other"], "the list did not follow: \(h.snippetsModel.rows.map(\.name))")
        h.snippetsModel.query = "zzz"
        h.expect(h.snippetsModel.rows.isEmpty, "shown though nothing matches")
    },
    Check(name: "snippets panel: Return chooses when it comes up, and once") { h in
        var chosen: [String] = []
        let model = h.menuModel(["one", "two"], chosen: { id, stays in chosen.append("\(id) \(stays)") })
        _ = model.command(#selector(NSResponder.insertNewline(_:)))
        h.expect(chosen.isEmpty, "chosen as Return went down")
        model.returnReleased()
        h.expect(chosen.count == 1 && chosen.first?.hasSuffix(" 0.0") == true, "chosen: \(chosen)")
        model.returnReleased()
        _ = model.command(#selector(NSResponder.insertNewline(_:)))
        model.returnReleased()
        model.pick(at: 1, mouse: true)
        h.expect(chosen.count == 1, "chosen again: \(chosen)")
    },
    Check(name: "snippets panel: a choice with the mouse can still be dismissed") { h in
        var chosen: [TimeInterval] = []
        var dismissals = 0
        let model = h.menuModel(["one"], chosen: { _, stays in chosen.append(stays) }, dismissed: { dismissals += 1 })
        model.pick(at: 0, mouse: true)
        model.pick(at: 0, mouse: true)
        model.cancel()
        h.expect(chosen == [0.5] && dismissals == 1, "chosen \(chosen), dismissed \(dismissals)")
    },
    Check(name: "snippets panel: a new search selects the first result") { h in
        let model = h.menuModel(["aa", "ab", "ac"], chosen: { _, _ in })
        model.move(by: 2)
        h.expect(model.selection == 2, "did not move")
        model.query = "a"
        h.expect(model.selection == 0, "the selection stayed at \(model.selection)")
    },
    Check(name: "snippets panel: without the keyboard it closes") { h in
        var dismissals = 0
        let without = h.menuModel(["one"], chosen: { _, _ in }, dismissed: { dismissals += 1 })
        SnippetMenuPanel.expectKeyboard(without, isKey: { false }, after: 0.05)
        h.pump(0.2)
        h.expect(dismissals == 1, "stayed open without the keyboard")
        let with = h.menuModel(["one"], chosen: { _, _ in }, dismissed: { dismissals += 1 })
        SnippetMenuPanel.expectKeyboard(with, isKey: { true }, after: 0.05)
        h.pump(0.2)
        h.expect(dismissals == 1, "closed though it had the keyboard")
    },
    Check(name: "snippets panel: Dexterity's menu shortcuts do nothing, the editing ones are the field's") { h in
        let panel = MenuPanel()
        func event(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        h.expect(panel.performKeyEquivalent(with: event(12, "q", .command)), "⌘Q goes on to the menu")
        h.expect(panel.performKeyEquivalent(with: event(43, ",", .command)), "⌘, goes on to the menu")
        h.expect(!panel.performKeyEquivalent(with: event(123, "", .command)), "⌘← does not reach the field")
        h.expect(MenuPanel.editing("a", .command) == #selector(NSResponder.selectAll(_:)), "⌘A")
        h.expect(MenuPanel.editing("v", .command) == #selector(NSText.paste(_:)), "⌘V")
        h.expect(MenuPanel.editing("z", [.command, .shift]) != nil, "⇧⌘Z")
        h.expect(MenuPanel.editing("q", .command) == nil && MenuPanel.editing("v", [.command, .option]) == nil, "more than editing")
    },
    Check(name: "snippets: a new one is saved and can be edited") { h in
        h.snippetsModel.open()
        let made = h.makeSnippet("Address", ";addr", "12 Main Street")
        h.expect(h.savedSnippets().map(\.text) == ["12 Main Street"], "not saved")
        h.expect(!h.snippetsModel.isDirty && !h.snippetsModel.canSave, "a saved draft still looks changed")
        h.snippetsModel.draft?.text = "13 Main Street"
        h.expect(h.snippetsModel.canSave, "a change cannot be saved")
        h.expect(h.snippetsModel.save(), "the change did not save")
        h.expect(h.savedSnippets().map(\.text) == ["13 Main Street"] && h.savedSnippets().first?.id == made.id, "the change is not there")
    },
    Check(name: "snippets: a file changed outside is not written over") { h in
        h.snippetsModel.open()
        var other = h.makeSnippet("Address", ";addr", "mine")
        h.snippetsModel.draft?.text = "edited"
        other.text = "outside"
        h.writeOutside([other])
        h.expect(h.snippetsModel.conflict == .changed, "no conflict: \(String(describing: h.snippetsModel.conflict))")
        h.expect(!h.snippetsModel.canSave && !h.snippetsModel.save(), "it can be saved over the outside change")
        h.expect(h.savedSnippets().map(\.text) == ["outside"], "the file was written over")
        h.expect(h.snippetsModel.keptVersionWaits, "not said that a kept version waits")
        h.snippetsModel.keepMine()
        h.expect(h.snippetsModel.save(), "Keep Mine did not save")
        h.expect(h.savedSnippets().map(\.text) == ["edited"], "Keep Mine is not in the file")
        h.expect(h.snippetsModel.isWaiting(other.id), "said that it waits, but it is approved")
    },
    Check(name: "snippets: one deleted outside and kept needs no approval, and none is announced") { h in
        h.snippetsModel.open()
        let made = h.makeSnippet("Address", ";addr", "mine")
        h.snippetsModel.draft?.text = "edited"
        h.writeOutside([])
        h.expect(h.snippetsModel.conflict == .deleted, "the deletion is not said")
        h.expect(!h.snippetsModel.keptVersionWaits, "said that a kept version waits")
        h.snippetsModel.keepMine()
        h.expect(h.snippetsModel.save(), "Keep Mine did not save")
        h.expect(h.savedSnippets().map(\.text) == ["edited"], "Keep Mine is not in the file")
        h.expect(!h.snippetsModel.isWaiting(made.id), "it waits, but that was not said")
    },
    Check(name: "snippets: a change made outside never hides a draft behind the waiting card") { h in
        h.snippetsModel.open()
        var other = h.makeSnippet("Address", ";addr", "mine")
        h.snippetsModel.draft?.text = "edited"
        other.text = "outside"
        h.writeOutside([other])
        h.expect(h.snippetsModel.isWaiting(other.id), "it does not wait")
        h.expect(!h.snippetsModel.showsWaiting, "the unsaved text is hidden")
        h.snippetsModel.useSaved()
        h.expect(h.snippetsModel.showsWaiting, "the waiting card is not shown")
    },
    Check(name: "snippets: a change just before Save is seen") { h in
        h.snippetsModel.open()
        var other = h.makeSnippet("Address", ";addr", "mine")
        h.snippetsModel.draft?.text = "edited"
        other.text = "outside"
        let data = (try? JSONEncoder().encode(SnippetFile(snippets: [other]))) ?? Data()
        try? data.write(to: h.fake.root.appendingPathComponent("snippets.json"))
        // The window was not told yet.
        h.expect(!h.snippetsModel.save(), "saved over a change it was not told about")
        h.expect(String(decoding: (try? Data(contentsOf: h.fake.root.appendingPathComponent("snippets.json"))) ?? Data(), as: UTF8.self).contains("outside"),
                 "the file was written over")
    },
    Check(name: "snippets: an unchanged draft takes the outside version, a deleted one is said") { h in
        h.snippetsModel.open()
        var other = h.makeSnippet("Address", ";addr", "mine")
        other.text = "outside"
        h.writeOutside([other])
        h.expect(h.snippetsModel.draft?.text == "outside" && h.snippetsModel.conflict == nil, "did not take the outside version")
        h.snippetsModel.draft?.text = "edited"
        h.writeOutside([])
        h.expect(h.snippetsModel.conflict == .deleted, "the deletion is not said")
        h.snippetsModel.useSaved()
        h.expect(h.snippetsModel.draft == nil, "the draft of a deleted snippet stayed")
    },
    Check(name: "snippets: leaving a changed draft asks first") { h in
        h.snippetsModel.open()
        let first = h.makeSnippet("A", ";aa", "one")
        h.makeSnippet("B", ";bb", "two")
        h.snippetsModel.draft?.text = "changed"
        h.snippetsModel.request(.snippet(first.id))
        h.expect(h.snippetsModel.pendingSelection == .snippet(first.id) && h.snippetsModel.draft?.text == "changed", "left without asking")
        h.snippetsModel.leave(saving: false)
        h.expect(h.snippetsModel.draft?.id == first.id, "did not go")
        h.expect(h.savedSnippets().map(\.text) == ["one", "two"], "Discard saved")
    },
    Check(name: "snippets: clashing abbreviations are said, of snippets and typed rules") { h in
        h.snippetsModel.open()
        h.makeSnippet("Long", ";addr", "one")
        h.app.run(.upsertRule(rule: Rule(name: "Typed", trigger: .typedText(text: ";zz", wordStart: true, exactCase: false), actions: [.hideFrontApp])), quiet: true)
        h.snippetsModel.newSnippet()
        h.snippetsModel.draft?.abbreviation = ";ad"
        h.expect(h.snippetsModel.clashes.map(\.clash) == [.startOf("Long")], "start of another is not said")
        h.snippetsModel.draft?.abbreviation = ";zz"
        h.expect(h.snippetsModel.clashes.map(\.isRule) == [true], "the rule with the same abbreviation is not said")
    },
    Check(name: "snippets: approving approves exactly what was shown") { h in
        h.snippetsModel.open()
        h.writeOutside([Snippet(name: "Out", abbreviation: ";o", text: "shown")])
        let shown = h.snippetsModel.list.waiting
        h.expect(shown.count == 1, "it does not wait")
        var changed = shown[0].snippet
        changed.text = "swapped"
        let data = (try? JSONEncoder().encode(SnippetFile(snippets: [changed]))) ?? Data()
        try? data.write(to: h.fake.root.appendingPathComponent("snippets.json"))
        h.app.run(.reloadConfig, quiet: true)
        h.snippetsModel.approve(shown)
        h.snippetsModel.refresh()
        h.expect(h.snippetsModel.list.waiting.map(\.snippet.text) == ["swapped"], "a text that was not shown was approved")
        h.snippetsModel.approve(h.snippetsModel.list.waiting)
        h.expect(h.snippetsModel.list.waiting.isEmpty, "not approved")
    },
    Check(name: "snippets import: nothing is saved before it is confirmed, and duplicates follow the choice") { h in
        h.snippetsModel.open()
        h.makeSnippet("Address", ";addr", "mine")
        let url = h.temporaryFile("in.csv", "name,abbreviation,text\nNew,;new,hello\nTheirs,;addr,theirs\nBad,;b,\n")
        let importer = h.app.snippetImport
        importer.load(url)
        h.wait { !importer.isWorking }
        h.expect(importer.skipFirstRow && importer.columns == [.name, .abbreviation, .text], "columns: \(importer.columns)")
        h.expect(importer.preview?.plan.new.map(\.name) == ["New"], "new: \(String(describing: importer.preview?.plan.new.count))")
        h.expect(importer.preview?.plan.duplicates.count == 1 && importer.preview?.rejected == 1, "duplicates or rejected")
        h.expect(h.savedSnippets().count == 1, "saved before the confirmation")
        h.expect(importer.count == 1, "count with Skip")
        importer.duplicates = .replace
        h.expect(importer.count == 2, "count with Replace")
        importer.commit()
        h.wait { !importer.isPresented }
        h.expect(Set(h.savedSnippets().map(\.text)) == ["theirs", "hello"], "after Replace: \(h.savedSnippets().map(\.text))")
        h.expect(h.snippetsModel.list.waiting.isEmpty, "an imported snippet waits")
    },
    Check(name: "snippets import: cancel saves nothing and a late result is dropped") { h in
        let importer = h.app.snippetImport
        importer.load(h.temporaryFile("in.csv", "a,b\n"))
        importer.cancel()
        h.pump(0.3)
        h.expect(importer.preview == nil && !importer.isPresented && !importer.isWorking, "a late result came back")
        importer.commit()
        h.pump(0.2)
        h.expect(h.savedSnippets().isEmpty, "saved")
    },
    Check(name: "snippets import: choosing columns") { h in
        let importer = h.app.snippetImport
        importer.load(h.temporaryFile("in.csv", ";aa,first\n;bb,second\n"))
        h.wait { !importer.isWorking }
        importer.setColumn(0, to: .text)
        h.wait { !importer.isWorking }
        h.expect(importer.columns == [.text, .ignored], "a part is taken from two columns: \(importer.columns)")
        h.expect(importer.preview?.plan.new.map(\.text) == [";aa", ";bb"], "the columns did not change the preview")
        importer.setColumn(0, to: .ignored)
        h.wait { !importer.isWorking }
        h.expect(importer.preview == nil && importer.failure != nil && !importer.canImport, "a file without a text column can be imported")
    },
    Check(name: "snippets import: the list changed since the preview") { h in
        h.snippetsModel.open()
        let importer = h.app.snippetImport
        importer.load(h.temporaryFile("in.csv", "N,;addr,theirs\n"))
        h.wait { !importer.isWorking }
        h.makeSnippet("Address", ";addr", "mine")
        importer.duplicates = .replace
        importer.commit()
        h.pump(0.3)
        h.expect(h.savedSnippets().map(\.text) == ["mine"], "replaced something the preview did not show")
        h.expect(importer.failure != nil && importer.preview?.plan.duplicates.count == 1, "the new preview is not shown")
    },
    Check(name: "snippets: export and import again") { h in
        h.snippetsModel.open()
        h.makeSnippet("Address", ";addr", "12 Main Street\n{date}")
        let url = h.fake.root.appendingPathComponent("out.json")
        h.app.snippetImport.export(to: url)
        let importer = h.app.snippetImport
        importer.load(url)
        h.wait { !importer.isWorking }
        h.expect(importer.preview?.plan.duplicates.count == 1 && importer.preview?.plan.new.isEmpty == true, "not the same: \(importer.failure ?? "")")
    },
    Check(name: "snippets: a save that cleans what was typed is no change from outside") { h in
        let model = h.snippetsModel
        model.open()
        h.makeSnippet("A", ";aa", "one")
        model.draft?.name = "  B  "
        h.expect(model.save(), "did not save")
        h.expect(model.conflict == nil, "said to be changed outside: \(String(describing: model.conflict))")
    },
    Check(name: "snippets: an untouched new draft is thrown away without a question") { h in
        let model = h.snippetsModel
        model.open()
        let saved = h.makeSnippet("A", ";aa", "one")
        model.newSnippet()
        h.expect(!model.isDirty, "a new draft nobody touched counts as changed")
        model.request(.snippet(saved.id))
        h.expect(model.pendingSelection == nil && model.draft?.id == saved.id, "asked about an empty draft")
    },
    Check(name: "snippets: New while a new draft has changes asks") { h in
        let model = h.snippetsModel
        model.open()
        model.newSnippet()
        model.draft?.text = "typed"
        model.newSnippet()
        h.expect(model.pendingSelection != nil, "New did nothing")
        model.leave(saving: false)
        h.expect(model.draft?.text == "" && model.selection == .draft, "no fresh draft after discarding")
    },
    Check(name: "snippets panel: Control-M does not arm Return") { h in
        var chosen = 0
        let model = h.menuModel(["one"], chosen: { _, _ in chosen += 1 })
        model.currentKeyCode = { 46 }
        h.expect(model.command(#selector(NSResponder.insertNewline(_:))), "not taken")
        // Return that only ended an input method's composition comes up.
        model.returnReleased()
        h.expect(chosen == 0, "a snippet was chosen")
        model.currentKeyCode = { 36 }
        _ = model.command(#selector(NSResponder.insertNewline(_:)))
        model.returnReleased()
        h.expect(chosen == 1, "Return no longer chooses")
    },
    Check(name: "snippets panel: Tab does not leave the search field") { h in
        let model = h.menuModel(["one"], chosen: { _, _ in })
        h.expect(model.command(#selector(NSResponder.insertTab(_:))) && model.command(#selector(NSResponder.insertBacktab(_:))), "Tab moves the keyboard away")
    },
    Check(name: "snippets panel: what is typed in the search field is left as typed") { h in
        let editor = NSTextView()
        editor.isAutomaticQuoteSubstitutionEnabled = true
        editor.isAutomaticDashSubstitutionEnabled = true
        editor.isGrammarCheckingEnabled = true
        SnippetSearchField.plain(editor)
        h.expect(!editor.isAutomaticQuoteSubstitutionEnabled && !editor.isAutomaticDashSubstitutionEnabled && !editor.isGrammarCheckingEnabled, "quotes, dashes or grammar")
    },
    Check(name: "snippets: undo does not cross to another snippet with the same text") { h in
        let insertion = TextInsertion()
        func editor(_ owner: String, _ text: String) -> PlainTextEditor {
            PlainTextEditor(text: .constant(text), insertion: insertion, label: "Text", owner: owner)
        }
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: editor("a", "one"))
        window.contentView = host
        h.pump(0.3)
        func find(_ view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(find).first }
        guard let view = find(host) else { return h.expect(false, "no text view") }
        view.insertText("!", replacementRange: NSRange(location: 3, length: 0))
        h.expect(view.undoManager?.canUndo == true, "nothing to undo, so nothing is checked")
        host.rootView = editor("b", "one!")
        h.pump(0.3)
        h.expect(view.undoManager?.canUndo == false, "the other snippet can undo this one's edit")
        window.contentView = nil
        window.close()
    },
    Check(name: "snippets import: the choice for duplicates is read when the import runs") { h in
        h.snippetsModel.open()
        h.makeSnippet("Address", ";addr", "mine")
        let importer = h.app.snippetImport
        importer.load(h.temporaryFile("in.csv", "N,;addr,theirs\nM,;new,hello\n"))
        h.wait { !importer.isWorking }
        importer.duplicates = .replace
        importer.commit()
        importer.duplicates = .skip
        h.wait { !importer.isPresented }
        h.expect(Set(h.savedSnippets().map(\.text)) == ["mine", "hello"], "the old choice was used: \(h.savedSnippets().map(\.text))")
    },
    Check(name: "snippets import: a change made while it starts stops it") { h in
        h.snippetsModel.open()
        let importer = h.app.snippetImport
        importer.load(h.temporaryFile("in.csv", "N,;addr,theirs\n"))
        h.wait { !importer.isWorking }
        importer.duplicates = .replace
        importer.commit()
        h.writeOutside([Snippet(name: "Address", abbreviation: ";addr", text: "mine")])
        h.pump(0.3)
        h.expect(h.savedSnippets().map(\.text) == ["mine"], "replaced something the preview did not show: \(h.savedSnippets().map(\.text))")
        h.expect(importer.failure != nil, "nothing is said")
    },
    Check(name: "snippets: closing the window drops the texts, a changed draft stays") { h in
        h.snippetsModel.open()
        h.makeSnippet("A", ";aa", "one")
        h.snippetsModel.close()
        h.expect(h.snippetsModel.draft == nil && h.snippetsModel.list.snippets.isEmpty, "texts kept after closing")
        h.snippetsModel.open()
        h.snippetsModel.newSnippet()
        h.snippetsModel.draft?.text = "unsaved"
        h.snippetsModel.close()
        h.expect(h.snippetsModel.draft?.text == "unsaved", "a changed draft was lost")
    }
]
