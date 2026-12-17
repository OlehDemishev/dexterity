import SwiftUI
import DexterityCore

/// The editor of one rule: "When <trigger> in <apps> do <actions>" (#6, ADR-0017).
/// Edits change the draft only; Save sends `upsertRule`.
struct RuleDetailView: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID

    @State private var showJSON = false
    @State private var confirmDelete: UUID?

    var body: some View {
        let binding = editor.binding(ruleID)
        let draft = binding.wrappedValue
        let state = editor.state(ruleID)

        VStack(spacing: 0) {
            Form {
                OutsideChangeBanner(ruleID: ruleID, state: state)
                if editor.isWaiting(ruleID) {
                    Section {
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: "hand.raised.fill")
                                .foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text("This rule waits for your approval and does not run until then. It was added or changed outside Dexterity.")
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Review…") { editor.selectWaitingList() }
                        }
                    }
                }

                Section {
                    TextField("Name", text: binding.name, prompt: Text(editor.displayName(ruleID)))
                    Toggle("Enabled", isOn: binding.enabled)
                }

                Section("When") {
                    TriggerField(ruleID: ruleID, trigger: binding.trigger)
                }

                Section("In") {
                    AppScopeEditor(ruleID: ruleID, draft: binding)
                }

                Section("Do") {
                    ActionListEditor(ruleID: ruleID, draft: binding)
                }

                DraftMessages(problems: draft.problems, warnings: editor.warnings(ruleID))
            }
            .formStyle(.grouped)

            Divider()
            bottomBar(draft: draft, state: state)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .navigationTitle(editor.displayName(ruleID))
        .navigationSubtitle(editor.sentence(draft).text)
        .sheet(isPresented: $showJSON) {
            RuleJSONView(draft: draft, saved: editor.session.savedRule(ruleID), state: state)
        }
        .confirmDeleteRule(id: $confirmDelete)
    }

    /// One row when it fits; in longer languages and a narrow window, two rows, never cut off (#41).
    private func bottomBar(draft: RuleDraft, state: RuleEditorSession.DraftState) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                ruleButtons
                Spacer()
                saveButtons(draft: draft, state: state)
            }
            VStack(alignment: .trailing) {
                HStack {
                    ruleButtons
                    Spacer()
                }
                saveButtons(draft: draft, state: state)
            }
        }
    }

    @ViewBuilder private var ruleButtons: some View {
        Button("Show JSON") { showJSON = true }
        Button("Duplicate") { editor.duplicate(ruleID) }
        Button("Delete…", role: .destructive) { confirmDelete = ruleID }
    }

    @ViewBuilder private func saveButtons(draft: RuleDraft, state: RuleEditorSession.DraftState) -> some View {
        HStack {
            if state == .new {
                Button("Discard") { editor.discardChanges(ruleID) }
            } else {
                Button("Revert") { editor.discardChanges(ruleID) }
                    .disabled(!state.hasUnsavedChanges)
                    .help("Go back to the saved rule")
            }
            Button("Save") {
                // End editing first, so a field that commits on focus loss (the wait seconds) is in the
                // draft before it is saved; then save on the next turn of the run loop.
                NSApp.keyWindow?.makeFirstResponder(nil)
                DispatchQueue.main.async { editor.save(ruleID) }
            }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!draft.canSave || !state.hasUnsavedChanges)
                .help(draft.canSave ? Text("Save this rule") : Text("Fix the problems listed above to save"))
        }
    }
}

/// Shown when the saved rule changed or disappeared outside the editor while this draft has changes.
private struct OutsideChangeBanner: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let state: RuleEditorSession.DraftState

    var body: some View {
        switch state {
        case .changedElsewhere:
            banner("This rule was changed outside the editor. Save to keep your version, or revert to use the saved one.",
                   button: "Use Saved Version")
        case .deletedElsewhere:
            banner("This rule was deleted outside the editor. Save to add it back, or discard your changes.",
                   button: "Discard Changes")
        default:
            EmptyView()
        }
    }

    private func banner(_ text: LocalizedStringKey, button: LocalizedStringKey) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(text)
                Spacer()
                Button(button) { editor.discardChanges(ruleID) }
            }
        }
    }
}

/// Why the draft cannot be saved, and what to know before saving.
private struct DraftMessages: View {
    @EnvironmentObject var editor: RuleEditorModel
    let problems: [DraftProblem]
    let warnings: [RuleWarning]

    var body: some View {
        if !problems.isEmpty || !warnings.isEmpty {
            Section {
                ForEach(problems, id: \.self) { problem in
                    Label {
                        Text(problem.message)
                    } icon: {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                    .accessibilityLabel("Cannot save: \(problem.message)")
                }
                ForEach(warnings, id: \.self) { warning in
                    HStack(alignment: .firstTextBaseline) {
                        Label {
                            Text(warning.message)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .accessibilityLabel("Warning: \(warning.message)")
                        if let pane = warning.settingsPane {
                            Spacer()
                            Button(pane.buttonTitle) { editor.openSystemSettings(pane) }
                                .fixedSize()
                                .help(pane.help)
                        }
                    }
                }
            }
        }
    }
}
