import SwiftUI
import DexterityCore

/// The Rules window (#6, ADR-0017): the rules on the left, each reading as a sentence; the selected
/// rule's editor on the right. A SwiftUI `Window` scene, not a hand-made NSWindow (#17).
struct RulesWindow: View {
    static let id = "rules"

    @EnvironmentObject var editor: RuleEditorModel
    @EnvironmentObject var model: AppModel
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        NavigationSplitView {
            RuleList()
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 440)
        } detail: {
            VStack(spacing: 0) {
                if let reason = model.status.approvalStoreProblem {
                    ApprovalStoreBanner(reason: reason)
                    Divider()
                }
                if let failure = editor.failure {
                    FailureBanner(text: failure) { editor.failure = nil }
                    Divider()
                }
                detail
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
        // Opening (rescan apps, read system gestures) and closing (stop a recording) are read from the
        // NSWindow, not from onAppear and onDisappear (#31).
        .background(WindowFinder { editor.attachWindow($0) })
        .onChange(of: editor.selection) { editor.cancelRecording(silently: true) }
        // Inactive app or minimized window: a forgotten recording must not take another app's key.
        .onChange(of: controlActiveState) {
            editor.windowActivityChanged(active: controlActiveState != .inactive)
        }
    }

    @ViewBuilder private var detail: some View {
        if editor.waitingListSelected {
            WaitingRulesDetail()
        } else if let id = editor.unreadableSelection, let rule = editor.unreadableRule(id) {
            UnreadableRuleDetail(rule: rule)
                .id(id)
        } else if let id = editor.selection, let waiting = editor.waitingEntry(id) {
            // Read-only until approved (ADR-0034).
            WaitingRuleDetail(waiting: waiting)
                .id(waiting.id)
        } else if let id = editor.selection, editor.draft(id) != nil {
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
}

/// A failed command, at the top of the window until dismissed or the next command succeeds.
private struct FailureBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text(text)
                .textSelection(.enabled)
            Spacer()
            Button("Dismiss", action: dismiss)
        }
        .padding(10)
        .background(.red.opacity(0.1))
    }
}

/// One row of the list: a rule, a rule that could not be read (#26), or the list of rules that wait for
/// approval (ADR-0034).
private enum ListItem: Hashable {
    case rule(UUID)
    case unreadable(UnreadableRuleID)
    case waitingList
}

/// The list of rules. Rows read "When … in … do …". Rules that could not be read come last, greyed out.
private struct RuleList: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject var editor: RuleEditorModel
    @State private var confirmDelete: UUID?
    @State private var confirmDeleteUnreadable: UnreadableRuleID?
    @State private var showingKeyRemaps = false
    @EnvironmentObject var model: AppModel

    /// One selection for both kinds of rows.
    private var selection: Binding<ListItem?> {
        Binding(
            get: {
                if editor.waitingListSelected { return .waitingList }
                if let id = editor.unreadableSelection { return .unreadable(id) }
                return editor.selection.map(ListItem.rule)
            },
            set: { item in
                switch item {
                case .rule(let id): editor.selection = id
                case .unreadable(let id): editor.unreadableSelection = id
                case .waitingList: editor.waitingListSelected = true
                case nil:
                    editor.selection = nil
                    editor.unreadableSelection = nil
                    editor.waitingListSelected = false
                }
            }
        )
    }

    var body: some View {
        List(selection: selection) {
            if !editor.waitingRules.isEmpty {
                WaitingListRow(count: editor.waitingRules.count)
                    .tag(ListItem.waitingList)
            }
            ForEach(editor.session.rows) { row in
                RuleRow(row: row)
                    .tag(ListItem.rule(row.id))
                    .contextMenu {
                        Button("Duplicate") { editor.duplicate(row.id) }
                            .disabled(editor.isWaiting(row.id))
                        Divider()
                        Button("Delete…", role: .destructive) { confirmDelete = row.id }
                    }
            }
            if !editor.unreadableRules.isEmpty {
                Section {
                    ForEach(editor.unreadableRules, id: \.id) { rule in
                        UnreadableRuleRow(rule: rule)
                            .tag(ListItem.unreadable(rule.id))
                            .contextMenu {
                                Button("Delete…", role: .destructive) { confirmDeleteUnreadable = rule.id }
                            }
                    }
                } header: {
                    UnreadableSectionHeader(count: editor.unreadableRules.count)
                }
            }
        }
        .onDeleteCommand {
            if let id = editor.unreadableSelection {
                confirmDeleteUnreadable = id
            } else if let id = editor.selection {
                confirmDelete = id
            }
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
            // Simple remaps of keys (#103): not rules, but made here too.
            ToolbarItem {
                Button {
                    showingKeyRemaps = true
                } label: {
                    Label(String(localized: "Key Remaps…", comment: "Toolbar button of the Rules window: opens the list of key remaps (one key acting as another)."), systemImage: "keyboard")
                }
                .help(Text("Make one key act as another, for every keyboard or one of them.", comment: "Tooltip of the Key Remaps button in the Rules window."))
            }
            // Snippets (#109) have their own window.
            ToolbarItem {
                Button {
                    openWindow(id: SnippetsWindow.id)
                } label: {
                    Label(String(localized: "Snippets…", comment: "Opens the Snippets window: saved texts that typing an abbreviation inserts."), systemImage: "text.quote")
                }
                .help(Text("Texts that are inserted when you type their abbreviation.", comment: "Tooltip of the Snippets button in the Rules window."))
            }
            // Every keyboard shortcut, with conflicts (#113).
            ToolbarItem {
                Button {
                    openWindow(id: ShortcutsWindow.id)
                } label: {
                    Label(String(localized: "Keyboard Shortcuts…", comment: "Opens the Shortcuts window: every keyboard shortcut of Dexterity and macOS in one list."), systemImage: "command")
                }
                .help(Text("Every keyboard shortcut of Dexterity and macOS, with conflicts.", comment: "Tooltip of the Shortcuts button in the Rules window."))
            }
            // Ready-made rules missing from the file, e.g. the middle click rules for an older file (#56).
            ToolbarItem {
                let readyMade = editor.readyMadeRules
                Menu {
                    ForEach(readyMade) { rule in
                        Button(rule.name) { editor.addReadyMade(rule) }
                    }
                } label: {
                    Label(String(localized: "Add Ready-Made Rule", comment: "Toolbar menu of the Rules window: adds one of Dexterity's ready-made rules (e.g. a middle click) that is not in the rule list."), systemImage: "text.badge.plus")
                }
                .disabled(readyMade.isEmpty)
                .help(Text("Add one of Dexterity's ready-made rules that is not in your list. It is added switched off.", comment: "Tooltip of the Add Ready-Made Rule menu in the Rules window."))
            }
        }
        .sheet(isPresented: $showingKeyRemaps) {
            KeyRemapSheet(model: model.keyRemaps)
        }
        .confirmDeleteRule(id: $confirmDelete)
        .confirmDeleteUnreadableRule(id: $confirmDeleteUnreadable)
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
            .help(row.draft.enabled ? Text("Turn this rule off") : Text("Turn this rule on"))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    // Invisible and direction characters in a name from the file are shown, not obeyed (ADR-0034).
                    Text(verbatim: VisibleText.make(row.draft.displayName(isNew: row.state == .new)).text)
                        .font(.headline)
                        .lineLimit(1)
                    if let conflict = conflictText {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel(conflict)
                            .help(conflict)
                    }
                    if editor.isWaiting(row.id) {
                        WaitingBadge()
                    }
                    if row.state.hasUnsavedChanges {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Unsaved changes")
                            .help("Unsaved changes")
                    }
                }
                // One localized sentence from DexterityCore; its three values in medium weight (#41).
                Text(Self.styled(sentence))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 3)
        .opacity(row.draft.enabled ? 1 : 0.6)
    }

    /// "macOS also uses this gesture: Mission Control", or nil.
    private var conflictText: String? {
        let gestures = editor.systemGestureConflicts(row.draft)
        guard !gestures.isEmpty else { return nil }
        let names = Loc.list(gestures.map(\.title))
        return String(localized: "macOS also uses this gesture: \(names)", comment: "Tooltip of a warning sign in the rule list. The value lists macOS gesture names, e.g. “Mission Control”.")
    }

    /// The rule sentence with the trigger, the apps and the actions in medium weight.
    static func styled(_ sentence: RuleSentence) -> AttributedString {
        var result = AttributedString()
        for segment in sentence.segments {
            var part = AttributedString(segment.text)
            if segment.argument != nil { part.font = .callout.weight(.medium) }
            result += part
        }
        return result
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
        let name = id.map { editor.displayName($0) } ?? ""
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
            if let id, editor.state(id) == .new {
                Text("This rule was never saved.")
            } else if let id, editor.state(id) == .deletedElsewhere {
                Text("It was already deleted from the rules file. This drops your unsaved changes.")
            } else {
                Text("A backup of the rules file is kept in the config folder.")
            }
        }
    }
}
