import SwiftUI
import DexterityCore

/// The Rules window (#6, ADR-0017): the rules on the left, each reading as a sentence; the selected
/// rule's editor on the right. A SwiftUI `Window` scene, not a hand-made NSWindow (#17).
struct RulesWindow: View {
    static let id = "rules"

    @EnvironmentObject var editor: RuleEditorModel

    var body: some View {
        NavigationSplitView {
            RuleList()
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 440)
        } detail: {
            if let id = editor.selection, editor.draft(id) != nil {
                RuleDetailView(ruleID: id)
                    .id(id)
            } else {
                ContentUnavailableView {
                    Label("No Rule Selected", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("Select a rule, or add one with the + button.")
                } actions: {
                    Button("Add Rule") { editor.newRule() }
                }
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear {
            editor.apps.scanIfNeeded(extraBundleIDs: editor.session.rules.flatMap {
                ($0.onlyInApps ?? []) + ($0.exceptApps ?? [])
            })
            NSApp.activate(ignoringOtherApps: true)
        }
        // The editor no longer needs the recording: stop it so the trackpad and keys work as usual.
        .onDisappear { editor.cancelRecording(silently: true) }
        .onChange(of: editor.selection) { editor.cancelRecording(silently: true) }
    }
}

/// The list of rules. Rows read "When … in … do …".
private struct RuleList: View {
    @EnvironmentObject var editor: RuleEditorModel
    @State private var confirmDelete: UUID?

    var body: some View {
        List(selection: $editor.selection) {
            ForEach(editor.session.rows) { row in
                RuleRow(row: row)
                    .tag(row.id)
                    .contextMenu {
                        Button("Duplicate") { editor.duplicate(row.id) }
                        Divider()
                        Button("Delete…", role: .destructive) { confirmDelete = row.id }
                    }
            }
        }
        .onDeleteCommand {
            if let id = editor.selection { confirmDelete = id }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    editor.newRule()
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
                .help("Add a rule")
                .keyboardShortcut("n", modifiers: .command)
            }
        }
        .confirmDeleteRule(id: $confirmDelete)
    }
}

private struct RuleRow: View {
    @EnvironmentObject var editor: RuleEditorModel
    /// Observed so the sentence shows app names once the scan is done.
    @EnvironmentObject var apps: InstalledApps
    let row: RuleEditorSession.Row

    var body: some View {
        let sentence = editor.sentence(row.draft)
        HStack(alignment: .top, spacing: 8) {
            Toggle("Enabled", isOn: Binding(
                get: { row.draft.enabled },
                set: { editor.setEnabled(row.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(row.draft.enabled ? "Turn this rule off" : "Turn this rule on")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(row.state == .new && row.draft.name.isEmpty ? "New rule" : row.draft.effectiveName)
                        .font(.headline)
                        .lineLimit(1)
                    if row.state.hasUnsavedChanges {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Unsaved changes")
                            .help("Unsaved changes")
                    }
                }
                Text("When \(Text(sentence.trigger).fontWeight(.medium)) in \(Text(sentence.apps).fontWeight(.medium)), do \(Text(sentence.actions).fontWeight(.medium))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 3)
        .opacity(row.draft.enabled ? 1 : 0.6)
    }
}

extension View {
    /// "Delete rule?" confirmation used by the list and the editor.
    func confirmDeleteRule(id: Binding<UUID?>) -> some View {
        modifier(ConfirmDeleteRule(id: id))
    }
}

private struct ConfirmDeleteRule: ViewModifier {
    @EnvironmentObject var editor: RuleEditorModel
    @Binding var id: UUID?

    func body(content: Content) -> some View {
        let name = id.flatMap { editor.draft($0)?.effectiveName } ?? ""
        content.confirmationDialog(
            "Delete “\(name)”?",
            isPresented: Binding(get: { id != nil }, set: { if !$0 { id = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let id { editor.delete(id) }
                id = nil
            }
        } message: {
            if let id, editor.session.savedRule(id) == nil {
                Text("This rule was never saved.")
            } else {
                Text("A backup of the rules file is kept in the config folder.")
            }
        }
    }
}
