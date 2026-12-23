import SwiftUI
import UniformTypeIdentifiers
import DexterityCore

/// The Snippets window (#109, ADR-0054): the snippets on the left, the selected one's editor on the right. A SwiftUI
/// `Window` scene. Never restored by the system: nothing typed in it is kept anywhere but snippets.json.
struct SnippetsWindow: View {
    static let id = "snippets"

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var snippets: SnippetsModel
    @EnvironmentObject var importer: SnippetImportModel
    @State private var tracker = SceneWindowTracker()

    var body: some View {
        NavigationSplitView {
            SnippetSidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 420)
        } detail: {
            VStack(spacing: 0) {
                if let reason = model.status.approvalStoreProblem {
                    ApprovalStoreBanner(reason: reason)
                    Divider()
                }
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(WindowFinder { window in
            window.isRestorable = false
            tracker.onOpen = {
                snippets.open()
                model.editor.apps.scan(extraBundleIDs: [])
            }
            tracker.onClose = {
                importer.cancel()
                snippets.close()
            }
            tracker.attach(window)
        })
        .onChange(of: model.status.snippetsRevision) { snippets.statusChanged() }
        .confirmationDialog(
            Text("Save the changes to this snippet?", comment: "Title of the confirmation when another snippet is chosen while one has changes that are not saved."),
            isPresented: Binding(get: { snippets.pendingSelection != nil }, set: { if !$0 { snippets.pendingSelection = nil } }),
            titleVisibility: .visible
        ) {
            Button("Save") { snippets.leave(saving: true) }
                .disabled(!snippets.canSave)
            Button("Discard", role: .destructive) { snippets.leave(saving: false) }
            Button("Cancel", role: .cancel) { snippets.pendingSelection = nil }
        }
        .sheet(isPresented: Binding(get: { importer.isPresented }, set: { if !$0 { importer.cancel() } })) {
            SnippetImportSheet()
        }
    }

    @ViewBuilder private var detail: some View {
        switch snippets.selection {
        case .waiting:
            WaitingSnippetsDetail()
        case .snippet, .draft:
            SnippetEditorView()
        case nil:
            ContentUnavailableView {
                Label("No Snippet Selected", systemImage: "text.quote")
            } description: {
                Text("Select a snippet, or add one with the + button.")
            } actions: {
                Button("New Snippet") { snippets.newSnippet() }
            }
        }
    }
}

/// The left side: search, the row of waiting snippets, the list, and how many entries are not used.
struct SnippetSidebar: View {
    @EnvironmentObject var snippets: SnippetsModel
    @EnvironmentObject var importer: SnippetImportModel

    private var selection: Binding<SnippetsModel.Selection?> {
        // A search that hides the selected row is no reason to leave the editor.
        Binding(get: { snippets.selection }, set: { if let target = $0 { snippets.request(target) } })
    }

    var body: some View {
        VStack(spacing: 0) {
            SnippetRows(model: snippets, number: snippets.rowsNumber, rows: snippets.rows,
                        waiting: snippets.list.waiting.count, selection: snippets.selection, asks: snippets.pendingSelection != nil, chosen: selection)
                .equatable()
                .searchable(text: $snippets.query, placement: .sidebar, prompt: Text(verbatim: searchPrompt))
            footer
        }
        .confirmationDialog(
            Text("Delete this snippet?", comment: "Title of the confirmation."),
            isPresented: Binding(get: { snippets.pendingDelete != nil }, set: { if !$0 { snippets.pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: snippets.pendingDelete
        ) { id in
            Button("Delete", role: .destructive) { snippets.delete(id) }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    snippets.newSnippet()
                } label: {
                    Label("New Snippet", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            ToolbarItem {
                Menu {
                    Button("Import…") { importer.chooseFile() }
                    Button("Export…") { importer.export() }
                        .disabled(snippets.list.snippets.isEmpty)
                } label: {
                    Label("Import or Export", systemImage: "square.and.arrow.up.on.square")
                }
                .help(Text("Import or Export", comment: "Toolbar menu of the Snippets window."))
            }
        }
    }

    private var searchPrompt: String {
        String(localized: "Search snippets", comment: "Placeholder of the search field of the snippets panel and of the Snippets window.")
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
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }
}

/// The list itself, drawn again only when it or the selection changed: a key in the editor changes the draft, and laying
/// out 5,000 rows again for that is felt. So it takes values and observes nothing.
private struct SnippetRows: View, Equatable {
    let model: SnippetsModel
    let number: Int
    let rows: [Snippet]
    let waiting: Int
    let selection: SnippetsModel.Selection?
    /// The question about unsaved changes is up: the list highlights the other row already, and on Cancel is drawn again
    /// to put the highlight back.
    let asks: Bool
    let chosen: Binding<SnippetsModel.Selection?>

    static func == (a: SnippetRows, b: SnippetRows) -> Bool { a.number == b.number && a.selection == b.selection && a.asks == b.asks }

    var body: some View {
        List(selection: chosen) {
            if waiting > 0 {
                WaitingSnippetsRow(count: waiting)
                    .tag(SnippetsModel.Selection.waiting)
            }
            ForEach(rows) { snippet in
                SnippetRow(model: model, snippet: snippet, isWaiting: model.isWaiting(snippet.id))
                    .tag(SnippetsModel.Selection.snippet(snippet.id))
            }
        }
    }
}

private struct SnippetRow: View {
    let model: SnippetsModel
    let snippet: Snippet
    let isWaiting: Bool

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { snippet.enabled }, set: { model.setEnabled(snippet.id, $0) })) {
                Text("Enabled")
            }
            .labelsHidden()
            .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: SnippetsModel.title(snippet)).lineLimit(1)
                if !snippet.abbreviation.isEmpty {
                    Text(verbatim: SnippetMenu.preview(snippet.abbreviation))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if isWaiting { WaitingBadge() }
        }
        .contextMenu {
            Button("Delete…", role: .destructive) { model.pendingDelete = snippet.id }
        }
    }
}
