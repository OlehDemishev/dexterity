import SwiftUI
import DexterityCore

/// The section Snippets of the main window (#109, #180, ADR-0054, ADR-0064): the snippets at the left, the chosen one's editor
/// at the right. Its models are open exactly while it is chosen and the window is open (`MainWindowModel`), and nothing typed in
/// it is kept anywhere but snippets.json.
struct SnippetsSectionView: View {
    @ObservedObject var window: MainWindowModel
    @ObservedObject var snippets: SnippetsModel
    @ObservedObject var importer: SnippetImportModel
    @EnvironmentObject var model: AppModel

    var body: some View {
        ListDetailSplit(window: window, dividerLabel: Text("Width of the snippet list", comment: "Read by VoiceOver for the line that is dragged to make the list of snippets wider.")) {
            SnippetListColumn()
        } detail: {
            VStack(spacing: 0) {
                if let reason = model.status.approvalStoreProblem {
                    ApprovalStoreBanner(reason: reason)
                }
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Look.pageGround)
        }
        .tint(Look.accentFill)
        .environmentObject(snippets)
        .environmentObject(importer)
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
        .scaledSheet(isPresented: Binding(get: { importer.isPresented }, set: { if !$0 { importer.cancel() } })) {
            SnippetImportSheet()
                .environmentObject(snippets)
                .environmentObject(importer)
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
                    .buttonStyle(LookButtonStyle(kind: .prominent))
            }
            .background(alignment: .top) {
                Color.clear.frame(height: 36).background(WindowDragArea())
            }
        }
    }
}
