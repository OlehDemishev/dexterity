import Foundation
import DexterityCore

/// The state of the section Snippets (#109, ADR-0054): the list, the one draft being edited, and what happens when
/// snippets.json changes under it. Everything goes through commands (ADR-0003). Lives as long as the app, so a draft
/// survives leaving the section and closing the window. Nothing of it is stored, logged or restored by the system.
final class SnippetsModel: ObservableObject {
    /// What the right side shows.
    enum Selection: Hashable {
        case snippet(String)
        case draft
        case waiting
    }

    /// The saved snippet changed or went while the draft was open.
    enum Conflict: Equatable {
        case changed
        case deleted
    }

    @Published private(set) var list = SnippetList(snippets: [], waiting: []) {
        didSet { listChanged() }
    }
    @Published var query = "" {
        didSet { if query != oldValue { filterRows() } }
    }
    /// The snippets the list shows. Kept, not worked out at every look: with 5,000 that is felt at every key.
    @Published private(set) var rows: [Snippet] = []
    /// Another number for every other list of rows or of waiting ones: what the list on screen is compared by.
    private(set) var rowsNumber = 0
    @Published private(set) var selection: Selection?
    /// The snippet being edited, and the saved one it was made from (nil: new).
    @Published var draft: Snippet?
    @Published private(set) var original: Snippet?
    @Published private(set) var conflict: Conflict?
    /// Why the last command failed.
    @Published var failure: String?
    /// Where the user wants to go while the draft has changes that are not saved.
    @Published var pendingSelection: Selection?
    /// The snippet the list's context menu asked to delete: it is asked about first, like everywhere else.
    @Published var pendingDelete: String?

    private unowned let app: AppModel
    private var isOpen = false
    private var revisionSeen: Int?
    private var waitingIDs: Set<String> = []
    /// Worked out from the list when first needed, or beside the main thread right after it changed.
    private var search: SnippetMenu.Search?
    private var clashOthers: [SnippetAbbreviationClash.Other]?
    /// The snippets' clashes of the draft as it was last asked about: a key in the text changes none of them.
    private var clashesSeen: (id: String, abbreviation: String, exactCase: Bool, wordStart: Bool, found: [(clash: SnippetAbbreviationClash, isRule: Bool)])?
    private var titles: [String: Snippet] = [:]
    private var listNumber = 0

    init(app: AppModel) {
        self.app = app
    }

    // MARK: - The section

    func open() {
        isOpen = true
        refresh()
    }

    /// The texts are dropped as the section goes; a draft with changes stays.
    func close() {
        isOpen = false
        if !isDirty { discard() }
        list = SnippetList(snippets: [], waiting: [])
        query = ""
        failure = nil
        pendingSelection = nil
        pendingDelete = nil
    }

    /// Called whenever the status changes: reads the list again only if the snippets did.
    func statusChanged() {
        guard isOpen, app.status.snippetsRevision != revisionSeen else { return }
        refresh()
    }

    func refresh() {
        revisionSeen = app.status.snippetsRevision
        // Not through `run`: it would refresh, and be asked again from inside.
        guard case .snippets(let fresh) = app.engine.execute(.listSnippets, from: .ui) else { return }
        list = fresh
        follow()
    }

    /// The draft against what is saved now.
    private func follow() {
        guard let draft, let original else {
            if case .waiting = selection, list.waiting.isEmpty { selection = nil }
            return
        }
        guard let saved = list.snippets.first(where: { $0.id == draft.id }) else {
            if isDirty {
                conflict = .deleted
            } else {
                discard()
            }
            return
        }
        if saved == original {
            conflict = nil
        } else if !isDirty || saved == draft {
            self.draft = saved
            self.original = saved
            conflict = nil
        } else {
            conflict = .changed
        }
    }

    // MARK: - The list

    private func listChanged() {
        listNumber += 1
        waitingIDs = Set(list.waiting.map(\.snippet.id))
        search = nil
        clashOthers = nil
        clashesSeen = nil
        titles = Dictionary(list.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        filterRows()
        guard search == nil, !list.snippets.isEmpty else { return }
        let number = listNumber, snippets = list.snippets
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let prepared = SnippetMenu.Search(snippets.map(SnippetMenuEntry.init))
            DispatchQueue.main.async {
                guard let self, number == self.listNumber, self.search == nil else { return }
                self.search = prepared
            }
        }
    }

    private func filterRows() {
        let snippets = list.snippets
        rowsNumber += 1
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            rows = snippets
            return
        }
        let search = search ?? SnippetMenu.Search(snippets.map(SnippetMenuEntry.init))
        self.search = search
        rows = search.matches(query).map { snippets[$0] }
    }

    func isWaiting(_ id: String) -> Bool { waitingIDs.contains(id) }

    // MARK: - The draft

    var isDirty: Bool {
        guard let draft else { return false }
        // A new one nobody has touched is nothing to lose.
        guard let original else { return draft != Snippet(id: draft.id, text: "") }
        return draft != original
    }

    /// What is saved of the draft: the name cleaned and the abbreviation in its one spelling, as the engine saves it.
    private var cleaned: Snippet? {
        guard var snippet = draft else { return nil }
        snippet.name = OwnShape.clean(name: snippet.name)
        snippet.abbreviation = Abbreviation.canonical(snippet.abbreviation)
        return snippet
    }

    /// The read-only card of a waiting snippet takes the editor's place, but never over changes that are not saved: the
    /// user's text stays in sight, with what happened to the file.
    var showsWaiting: Bool {
        guard let draft else { return false }
        return isWaiting(draft.id) && !isDirty
    }

    var problem: SnippetProblem? { cleaned?.problem }

    var canSave: Bool { isDirty && problem == nil && conflict == nil }

    /// Asked for by a click in the list: a draft with changes is not thrown away without a word.
    func request(_ target: Selection?) {
        // "New" over a new draft with changes is a fresh one, asked about like any other leave.
        guard target != selection || (target == .draft && isDirty) else { return }
        if isDirty {
            pendingSelection = target ?? .draft
        } else {
            go(to: target)
        }
    }

    func newSnippet() {
        request(.draft)
    }

    /// The answer to "discard the changes?": Save, then go, or throw them away.
    func leave(saving: Bool) {
        guard let target = pendingSelection else { return }
        pendingSelection = nil
        if saving, !save() { return }
        discard()
        // "New" asked for while a new draft had changes comes here as `.draft`.
        go(to: target)
    }

    private func go(to target: Selection?) {
        failure = nil
        conflict = nil
        switch target {
        case .snippet(let id):
            guard let snippet = list.snippets.first(where: { $0.id == id }) else { return discard() }
            selection = target
            original = snippet
            draft = snippet
        case .draft:
            selection = .draft
            original = nil
            draft = Snippet(text: "")
        case .waiting:
            discard()
            selection = .waiting
        case nil:
            discard()
        }
    }

    func discard() {
        selection = nil
        draft = nil
        original = nil
        conflict = nil
    }

    /// Takes what the file holds now, or forgets a draft of a deleted snippet.
    func useSaved() {
        guard let draft else { return }
        if let saved = list.snippets.first(where: { $0.id == draft.id }) {
            self.draft = saved
            original = saved
            conflict = nil
        } else {
            discard()
        }
    }

    /// Keep Mine leads to a version that waits for approval: the one it replaces waits. A snippet that was deleted outside is
    /// saved as a new one of the user's, and one Dexterity changed itself (an import) is approved.
    var keptVersionWaits: Bool { conflict != nil && draft.map { isWaiting($0.id) } == true }

    /// Keeps the draft: the next save goes over what the file holds now (or adds it again).
    func keepMine() {
        guard let draft else { return }
        original = list.snippets.first { $0.id == draft.id }
        conflict = nil
    }

    @discardableResult
    func save() -> Bool {
        // What is saved may have changed since the list was read.
        refresh()
        guard conflict == nil, let snippet = cleaned, snippet.problem == nil else { return false }
        let basedOn = original?.fingerprint.value
        guard run(.saveSnippet(snippet: snippet, basedOn: basedOn)) else { return false }
        // The list was followed while the draft was still as typed: what differs is the cleaning, not a change from outside.
        conflict = nil
        draft = snippet
        original = list.snippets.first { $0.id == snippet.id } ?? snippet
        draft = original
        selection = .snippet(snippet.id)
        return true
    }

    func delete(_ id: String) {
        guard run(.deleteSnippet(id: id)) else { return }
        if draft?.id == id { discard() }
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        // The draft's own switch follows: on and off is saved at once, the rest with Save.
        let wasDraft = draft?.id == id
        if wasDraft {
            draft?.enabled = enabled
            original?.enabled = enabled
        }
        if !run(.setSnippetEnabled(id: id, enabled: enabled)), wasDraft {
            draft?.enabled = !enabled
            original?.enabled = !enabled
            // The list was followed with the switch still moved: a draft with changes would take that for a conflict.
            follow()
        }
    }

    /// Exactly the fingerprints shown.
    func approve(_ waiting: [WaitingSnippet]) {
        _ = run(.approveSnippets(fingerprints: waiting.map(\.fingerprint)))
    }

    private func run(_ command: Command) -> Bool {
        failure = nil
        let result = app.run(command, quiet: true)
        defer { refresh() }
        if case .failed(let text) = result {
            app.message = nil
            failure = text
            return false
        }
        return result == .ok
    }

    // MARK: - Warnings

    /// The snippets and rules whose abbreviation gets in the way of the draft's.
    var clashes: [(clash: SnippetAbbreviationClash, isRule: Bool)] {
        guard let draft, draft.enabled else { return [] }
        let rules = app.rules.compactMap { rule -> SnippetAbbreviationClash.Other? in
            guard rule.enabled, let typed = rule.trigger.typedParts else { return nil }
            return .init(name: rule.name, abbreviation: typed.text, exactCase: typed.exactCase, isRule: true, wordStart: typed.wordStart)
        }
        let typed = SnippetAbbreviationClash.find(draft.abbreviation, exactCase: draft.exactCase, wordStart: draft.wordStart, others: rules)
        return snippetClashes(of: draft) + typed.map { found in (found.clash.renamed { SnippetMenu.preview($0) }, true) }
    }

    private func snippetClashes(of draft: Snippet) -> [(clash: SnippetAbbreviationClash, isRule: Bool)] {
        if let seen = clashesSeen, seen.id == draft.id, seen.exactCase == draft.exactCase, seen.wordStart == draft.wordStart,
           seen.abbreviation.utf8.elementsEqual(draft.abbreviation.utf8) {
            return seen.found
        }
        // By id first: a snippet's title is worked out only if it clashes.
        let others = clashOthers ?? list.snippets.filter { $0.enabled && !$0.abbreviation.isEmpty }.map {
            SnippetAbbreviationClash.Other(name: $0.id, abbreviation: $0.abbreviation, exactCase: $0.exactCase, wordStart: $0.wordStart)
        }
        clashOthers = others
        let found = SnippetAbbreviationClash.find(draft.abbreviation, exactCase: draft.exactCase, wordStart: draft.wordStart,
                                                  others: others.filter { $0.name != draft.id })
            .map { found in (clash: found.clash.renamed { titles[$0].map(Self.title) ?? "" }, isRule: false) }
        clashesSeen = (draft.id, draft.abbreviation, draft.exactCase, draft.wordStart, found)
        return found
    }

    /// The name, else the abbreviation, else the start of the text, with nothing hidden in it.
    static func title(_ snippet: Snippet) -> String {
        for text in [snippet.name, snippet.abbreviation, snippet.text] where !text.isEmpty {
            return SnippetMenu.preview(text, length: SnippetLimits.maxNameLength)
        }
        return String(localized: "New snippet", comment: "Title of a snippet that has no name, abbreviation or text yet.")
    }
}
