import SwiftUI
import DexterityCore

/// The editor of one rule: "When <trigger> in <apps> do <actions>" (#6, ADR-0017).
/// Edits change the draft only; Save sends `upsertRule`.
struct RuleDetailView: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID

    @EnvironmentObject var model: AppModel
    @State private var showJSON = false
    @State private var confirmDelete: UUID?

    var body: some View {
        let binding = editor.binding(ruleID)
        let draft = binding.wrappedValue
        let state = editor.state(ruleID)

        GeometryReader { geometry in
            // Narrow: a card's heading stands above its content, and the drawing under the trigger.
            let narrow = geometry.size.width < 600
            VStack(spacing: 0) {
                header(binding)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        OutsideChangeBanner(ruleID: ruleID, state: state)
                        cards(binding, narrow: narrow)
                        DraftMessages(problems: draft.problems, warnings: editor.warnings(ruleID))
                    }
                    .padding(EdgeInsets(top: 2, leading: 22, bottom: 14, trailing: 22))
                }
                Rectangle().fill(Look.line).frame(height: 1)
                bottomBar(draft: draft, state: state)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
        }
        .background(Look.pageGround)
        .navigationTitle(editor.displayName(ruleID))
        .scaledSheet(isPresented: $showJSON) {
            RuleJSONView(draft: draft, saved: editor.session.savedRule(ruleID), state: state)
        }
        .confirmDeleteRule(id: $confirmDelete)
    }

    /// The name, large, and the rule's switch.
    private func header(_ binding: Binding<RuleDraft>) -> some View {
        HStack(spacing: 14) {
            TextField("Name", text: binding.name, prompt: Text(editor.displayName(ruleID)))
                .textFieldStyle(.plain)
                .labelsHidden()
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Look.text)
                .accessibilityLabel(Text("Name"))
            Text("Enabled")
                .font(.system(size: 13))
                .foregroundStyle(Look.quiet)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
            Toggle("Enabled", isOn: binding.enabled)
                .labelsHidden()
                .toggleStyle(LookSwitchStyle())
        }
        .padding(EdgeInsets(top: 18, leading: 22, bottom: 14, trailing: 22))
        .background(WindowDragArea())
    }

    @ViewBuilder private func cards(_ binding: Binding<RuleDraft>, narrow: Bool) -> some View {
        EditorCard(title: Text("When"), narrow: narrow) {
            when(binding, narrow: narrow)
        }
        EditorCard(title: Text("In"), narrow: narrow) {
            AppScopeEditor(ruleID: ruleID, draft: binding)
        }
        EditorCard(title: Text("While"), narrow: narrow) {
            ConditionListEditor(ruleID: ruleID, draft: binding)
        }
        EditorCard(title: Text("Do"), narrow: narrow) {
            ActionListEditor(ruleID: ruleID, draft: binding)
        }
        if editor.showsOutsideRun(ruleID) {
            OutsideRunCard(allowed: binding.allowExternalRun)
        }
    }

    @ViewBuilder private func when(_ binding: Binding<RuleDraft>, narrow: Bool) -> some View {
        // Through `setTrigger`: an edge chosen for a rule without actions gets its level (#65).
        let field = TriggerField(ruleID: ruleID, trigger: Binding(
            get: { binding.wrappedValue.trigger },
            set: { binding.wrappedValue.setTrigger($0) }
        ), suppressClick: binding.suppressClick)
        .frame(maxWidth: .infinity, alignment: .leading)

        let surface = TouchSurface(device: nil, settings: model.gestures)
        let picture = binding.wrappedValue.trigger.flatMap { TriggerPicture.of($0, surface: surface, shapes: editor.shapes) }
        // One view tree for both widths, so the trigger's popover and fields stay as the window is resized.
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
        layout {
            field
            if let picture {
                TrackpadPictureView(picture: picture, surface: surface)
            }
        }
    }

    /// Delete, Duplicate and the rest at the left, Revert and Save at the right: always in sight. One row when it fits; in
    /// longer languages and a narrow window, two, never cut off (#41).
    private func bottomBar(draft: RuleDraft, state: RuleEditorSession.DraftState) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                HStack(spacing: 8) { ruleButtons }
                Spacer(minLength: 6)
                saveButtons(draft: draft, state: state)
            }
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    ruleButtons
                    Spacer()
                }
                saveButtons(draft: draft, state: state)
            }
        }
    }

    @ViewBuilder private var ruleButtons: some View {
        Button("Delete…", role: .destructive) { confirmDelete = ruleID }
            .buttonStyle(LookButtonStyle())
        Button("Duplicate") { editor.duplicate(ruleID) }
            .buttonStyle(LookButtonStyle())
        Menu {
            Button("Show JSON") { showJSON = true }
            if editor.binding(ruleID).wrappedValue.allowExternalRun {
                Button {
                    guard let url = DexterityLink.run(editor.binding(ruleID).wrappedValue.name) else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                } label: {
                    Text("Copy Link", comment: "Menu item of a rule that links may run: copies its dexterity:// link.")
                }
                .disabled(editor.binding(ruleID).wrappedValue.name.isEmpty)
            } else {
                Button {
                    editor.update(ruleID) { $0.allowExternalRun = true }
                } label: {
                    Text("Allow Links to Run This Rule", comment: "Menu item of a rule: other apps and web pages may then run it through a dexterity:// link, after Save.")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(LookButtonStyle(square: true))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text("More Actions", comment: "Read by VoiceOver for the menu with the rarer things to do with a rule, such as Show JSON."))
        .help("Show JSON")
    }

    @ViewBuilder private func saveButtons(draft: RuleDraft, state: RuleEditorSession.DraftState) -> some View {
        HStack(spacing: 8) {
            if state.hasUnsavedChanges {
                HStack(spacing: 6) {
                    Circle().fill(Look.dot).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text("Unsaved changes")
                        .font(.system(size: 12))
                        .foregroundStyle(Look.quiet)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.trailing, 4)
            }
            if state == .new {
                Button("Discard") { editor.discardChanges(ruleID) }
                    .buttonStyle(LookButtonStyle())
            } else {
                Button("Revert") { editor.discardChanges(ruleID) }
                    .buttonStyle(LookButtonStyle())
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
                .buttonStyle(LookButtonStyle(kind: .prominent))
                .disabled(!draft.canSave || !state.hasUnsavedChanges)
                .help(draft.canSave ? Text("Save this rule") : Text("Fix the problems listed above to save"))
        }
    }
}

/// Links of other apps may run this rule (`Rule.allowExternalRun`): said as long as the draft or the saved rule allows it, with the
/// switch to end it (#153). It is switched on in the menu of the rule, never by Dexterity itself.
private struct OutsideRunCard: View {
    @Binding var allowed: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "link")
                .foregroundStyle(Look.quiet)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Links from other apps may run this rule.")
                    .foregroundStyle(Look.text)
                Text("Switch this off and save the rule to stop them.",
                     comment: "Under “Links from other apps may run this rule.”, beside its switch. “Them”: the links.")
                    .font(.callout)
                    .foregroundStyle(Look.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Links from other apps may run this rule.", isOn: $allowed)
                .labelsHidden()
                .toggleStyle(LookSwitchStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .lookCard()
        .accessibilityElement(children: .contain)
    }
}

/// One part of a rule, or of a snippet: its name in the accent, then what it holds.
struct EditorCard<Content: View>: View {
    let title: Text
    let narrow: Bool
    @ViewBuilder var content: Content

    var body: some View {
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            title
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Look.accentText)
                .frame(width: narrow ? nil : 76, alignment: .leading)
                .frame(minHeight: narrow ? 0 : 28)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lookCard()
        .accessibilityElement(children: .contain)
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
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Look.warningText)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button) { editor.discardChanges(ruleID) }
                .buttonStyle(LookButtonStyle())
        }
        .padding(10)
        .lookWarningBox()
    }
}

/// Why the draft cannot be saved, and what to know before saving.
private struct DraftMessages: View {
    @EnvironmentObject var editor: RuleEditorModel
    let problems: [DraftProblem]
    let warnings: [RuleWarning]

    var body: some View {
        if !problems.isEmpty || !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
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
                        WarningLabel {
                            Text(warning.message)
                        }
                        .accessibilityLabel("Warning: \(warning.message)")
                        if let pane = warning.settingsPane {
                            Spacer()
                            Button(pane.buttonTitle) { editor.openSystemSettings(pane) }
                                .buttonStyle(LookButtonStyle())
                                .fixedSize()
                                .help(pane.help)
                        }
                    }
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Look.text)
            .padding(.horizontal, 4)
        }
    }
}
