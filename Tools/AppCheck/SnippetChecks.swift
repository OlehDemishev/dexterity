import Foundation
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

let snippetChecks: [Check] = [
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
        h.snippetsModel.keepMine()
        h.expect(h.snippetsModel.save(), "Keep Mine did not save")
        h.expect(h.savedSnippets().map(\.text) == ["edited"], "Keep Mine is not in the file")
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
