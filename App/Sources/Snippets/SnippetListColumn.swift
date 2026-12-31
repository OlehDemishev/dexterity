import SwiftUI
import DexterityCore

/// The left side of the section Snippets: title, import and export, new, search, the row of waiting snippets, the list, and how
/// many entries are not used.
struct SnippetListColumn: View {
    @EnvironmentObject var snippets: SnippetsModel
    @EnvironmentObject var importer: SnippetImportModel
    /// Counts the ways from the search to the list.
    @State private var fromSearch = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            LookSearchField(text: $snippets.query, prompt: Text(verbatim: searchPrompt), label: Text(verbatim: searchPrompt),
                            toList: {
                guard !snippets.rows.isEmpty || !snippets.list.waiting.isEmpty else { return false }
                fromSearch += 1
                return true
            })
                .padding(.bottom, 8)
            rows(of: snippets)
                .equatable()
            footer
        }
        .background(Look.pageGround)
        .confirmationDialog(
            Text("Delete this snippet?", comment: "Title of the confirmation."),
            isPresented: Binding(get: { snippets.pendingDelete != nil }, set: { if !$0 { snippets.pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: snippets.pendingDelete
        ) { id in
            Button("Delete", role: .destructive) { snippets.delete(id) }
        }
    }

    /// The list with what it is compared by (`SnippetRows.==`). Not private: AppCheck checks that a key in the editor
    /// leaves it equal.
    func rows(of model: SnippetsModel) -> SnippetRows {
        SnippetRows(model: model, number: model.rowsNumber, rows: model.rows, waiting: model.list.waiting.count,
                    selection: model.selection, hidesAll: model.rows.isEmpty && !model.list.snippets.isEmpty,
                    fromSearch: fromSearch)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Snippets")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Look.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Menu {
                Button("Import…") { importer.chooseFile() }
                Button("Export…") { importer.export() }
                    .disabled(snippets.list.snippets.isEmpty)
            } label: {
                Image(systemName: "square.and.arrow.up.on.square")
            }
            .menuStyle(.button)
            .buttonStyle(LookButtonStyle(square: true))
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text("Import or Export", comment: "Button above the list of snippets: a menu to import or export snippets."))
            .help(Text("Import or Export", comment: "Button above the list of snippets: a menu to import or export snippets."))
            Button {
                snippets.newSnippet()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(LookButtonStyle(kind: .prominent, square: true))
            .accessibilityLabel(Text("New Snippet"))
            .help("New Snippet")
            .keyboardShortcut("n", modifiers: .command)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(WindowDragArea())
    }

    private var searchPrompt: String {
        String(localized: "Search snippets", comment: "Placeholder of the search field of the snippets panel and of the section Snippets.")
    }

    @ViewBuilder private var footer: some View {
        if snippets.list.unreadable > 0 || snippets.list.unused > 0 || importer.message != nil {
            VStack(alignment: .leading, spacing: 4) {
                if snippets.list.unreadable > 0 {
                    Text("\(snippets.list.unreadable) entries of the snippets file cannot be read. They are kept and not used.", comment: "Under the list of snippets. Plural.")
                }
                if snippets.list.unused > 0 {
                    Text("\(snippets.list.unused) snippets are beyond the most that are used. They are kept and not used.", comment: "Under the list of snippets. Plural.")
                }
                if let message = importer.message {
                    Text(verbatim: message).textSelection(.enabled)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Look.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
    }
}

/// The list itself, drawn again only when it or the selection changed: a key in the editor changes the draft, and working
/// through 5,000 rows again for that is felt. So it takes values and observes nothing. Its own selection, keys and VoiceOver,
/// like the list of rules: a `List` cannot take this look. The highlight is the editor's snippet, so while the question about
/// unsaved changes is up, and after Cancel, it has not moved.
struct SnippetRows: View, Equatable {
    let model: SnippetsModel
    let number: Int
    let rows: [Snippet]
    let waiting: Int
    let selection: SnippetsModel.Selection?
    /// The search leaves none of the snippets there are.
    let hidesAll: Bool
    /// Changes when the keyboard comes here from the search.
    let fromSearch: Int
    @FocusState private var focused: Bool

    static func == (a: SnippetRows, b: SnippetRows) -> Bool {
        a.number == b.number && a.selection == b.selection && a.fromSearch == b.fromSearch
    }

    private static let waitingID = "waiting-row"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if waiting > 0 {
                        waitingRow.id(Self.waitingID)
                    }
                    ForEach(rows) { snippet in
                        SnippetRow(model: model, snippet: snippet, isWaiting: model.isWaiting(snippet.id),
                                   selected: selection == .snippet(snippet.id), focused: focused,
                                   choose: { select(.snippet(snippet.id)) })
                    }
                    if hidesAll { nothingFound }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { go(to: items.step(from: selection, down: false)) }
            .onKeyPress(.downArrow) { go(to: items.step(from: selection, down: true)) }
            .onKeyPress(.home) { go(to: items.first) }
            .onKeyPress(.end) { go(to: items.last) }
            .onDeleteCommand(perform: deleteSelected)
            .onChange(of: selection) {
                switch selection {
                case .snippet(let id): proxy.scrollTo(id)
                case .waiting: proxy.scrollTo(Self.waitingID)
                case .draft, nil: break
                }
            }
            .onChange(of: fromSearch) {
                // What is chosen stays so while the list shows it.
                let items = items
                guard let item = selection.flatMap({ items.contains($0) ? $0 : nil }) ?? items.first else { return }
                select(item)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Snippets"))
        }
    }

    /// Made at a key press only.
    private var items: [SnippetsModel.Selection] {
        let snippets = rows.map { SnippetsModel.Selection.snippet($0.id) }
        return waiting > 0 ? [.waiting] + snippets : snippets
    }

    private func select(_ item: SnippetsModel.Selection) {
        focused = true
        model.request(item)
    }

    private func go(to item: SnippetsModel.Selection?) -> KeyPress.Result {
        guard let item else { return .ignored }
        select(item)
        return .handled
    }

    /// Only what the list shows: the Delete key must not ask about a snippet that the search hides.
    private func deleteSelected() {
        guard case .snippet(let id) = selection, rows.contains(where: { $0.id == id }) else { return }
        model.pendingDelete = id
    }

    private var waitingRow: some View {
        let selected = selection == .waiting
        return WaitingSnippetsRow(count: waiting)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .lookWarningBox()
            .overlay {
                if selected { RoundedRectangle(cornerRadius: Look.rowRadius).strokeBorder(Look.accentText, lineWidth: 2) }
            }
            .contentShape(Rectangle())
            .onTapGesture { select(.waiting) }
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(.waiting) }
    }

    private var nothingFound: some View {
        VStack(spacing: 10) {
            Text("No snippets found", comment: "In the list of snippets when the search leaves none.")
                .font(.system(size: 13))
                .foregroundStyle(Look.quiet)
            Button(String(localized: "Show All Snippets", comment: "Button under “No snippets found”: empties the search field.")) {
                model.query = ""
            }
            .buttonStyle(LookButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// One snippet: its name, its abbreviation, the sign for waiting and its switch.
private struct SnippetRow: View {
    let model: SnippetsModel
    let snippet: Snippet
    let isWaiting: Bool
    let selected: Bool
    let focused: Bool
    let choose: () -> Void

    var body: some View {
        let name = SnippetsModel.title(snippet)
        let abbreviation = snippet.abbreviation.isEmpty ? "" : SnippetMenu.preview(snippet.abbreviation)
        // A snippet that is off is quieter, but never too faint to read: no opacity.
        let primary = selected ? Look.selectionText : snippet.enabled ? Look.text : Look.quiet
        return HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1)
                    if isWaiting { WaitingBadge(onSelection: selected) }
                }
                if !abbreviation.isEmpty {
                    Text(verbatim: abbreviation)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(selected ? Look.selectionText : Look.quiet)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: choose)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: ([name] + signs).joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: abbreviation))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, choose)
            // On the snippet itself, not on its switch.
            .accessibilityActions {
                Button("Delete…") { model.pendingDelete = snippet.id }
            }
            Toggle(isOn: Binding(get: { snippet.enabled }, set: { model.setEnabled(snippet.id, $0) })) {
                Text(verbatim: name)
            }
            .labelsHidden()
            .toggleStyle(LookSwitchStyle(onSelection: selected))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Look.rowRadius).fill(selected ? Look.selection : Color.clear))
        .lookOutline(radius: Look.rowRadius, line: .clear)
        // Inside the outline, so that Increase Contrast does not cover it.
        .overlay {
            if selected && focused { RoundedRectangle(cornerRadius: Look.rowRadius - 2).strokeBorder(Look.selectionText, lineWidth: 1).padding(2) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .contextMenu {
            Button("Delete…", role: .destructive) { model.pendingDelete = snippet.id }
        }
    }

    private var signs: [String] {
        var texts: [String] = []
        if isWaiting { texts.append(String(localized: "Waits for your approval")) }
        if !snippet.enabled { texts.append(String(localized: "Off", comment: "A rule in the list is switched off, or no rule for an edge of the trackpad is on.")) }
        return texts
    }
}
