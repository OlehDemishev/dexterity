import SwiftUI
import DexterityCore

/// The editor of one snippet, in the look of the rule editor: the name and its switch at the head, then cards, and the bar with
/// Delete, Revert and Save, always in sight. A waiting one is read only (ADR-0034): it is approved or deleted in the list of
/// waiting snippets.
struct SnippetEditorView: View {
    @EnvironmentObject var snippets: SnippetsModel
    @State private var insertion = TextInsertion()
    @State private var showingHelp = false

    var body: some View {
        if let draft = snippets.draft {
            if snippets.showsWaiting {
                waiting(draft)
            } else {
                editor(draft)
            }
        }
    }

    private func waiting(_ snippet: Snippet) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    WarningSign(symbol: "hand.raised.fill", tint: Look.warningText)
                    Text("This snippet waits for your approval and is not inserted until then.")
                        .foregroundStyle(Look.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Review…") { snippets.request(.waiting) }
                        .buttonStyle(LookButtonStyle())
                }
                .font(.system(size: 13))
                .padding(12)
                .lookWarningBox()
                ForEach(snippets.list.waiting.filter { $0.snippet.id == snippet.id }) { entry in
                    WaitingSnippetCard(waiting: entry, canApprove: false)
                }
            }
            .padding(EdgeInsets(top: 18, leading: 22, bottom: 16, trailing: 22))
        }
        .background(alignment: .top) {
            Color.clear.frame(height: 18).background(WindowDragArea())
        }
    }

    private var field: Binding<Snippet> {
        Binding(get: { snippets.draft ?? Snippet(text: "") }, set: { snippets.draft = $0 })
    }

    private func editor(_ draft: Snippet) -> some View {
        GeometryReader { geometry in
            // Narrow: a card's heading stands above its content.
            let narrow = geometry.size.width < 600
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        banners
                        EditorCard(title: Text("When"), narrow: narrow) { typed }
                        EditorCard(title: Text("Text", comment: "Snippet editor: the text that is inserted."), narrow: narrow) { text(draft) }
                        EditorCard(title: Text("Insert", comment: "Snippet editor, heading of the card with how and in which apps the text is inserted. A verb or a noun, short."), narrow: narrow) { inserted }
                    }
                    .padding(EdgeInsets(top: 2, leading: 22, bottom: 14, trailing: 22))
                }
                Rectangle().fill(Look.line).frame(height: 1)
                bottomBar(draft)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
        }
        .background(Look.pageGround)
    }

    /// The name, large, and the snippet's switch.
    private var header: some View {
        HStack(spacing: 14) {
            TextField("Name", text: field.name, prompt: Text("Name"))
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
            Toggle("Enabled", isOn: field.enabled)
                .labelsHidden()
                .toggleStyle(LookSwitchStyle())
        }
        .padding(EdgeInsets(top: 18, leading: 22, bottom: 14, trailing: 22))
        .background(WindowDragArea())
    }

    @ViewBuilder private var banners: some View {
        if let failure = snippets.failure {
            WarningLabel.failure(failure)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let conflict = snippets.conflict {
            VStack(alignment: .leading, spacing: 8) {
                switch conflict {
                case .changed:
                    Text("This snippet was changed outside this window. Choose which version to keep before you save.", comment: "Snippet editor: the snippets file changed while the snippet was edited.")
                case .deleted:
                    Text("This snippet was deleted outside this window.", comment: "Snippet editor: the snippets file changed while the snippet was edited.")
                }
                if snippets.keptVersionWaits {
                    Text("A version you keep has to be approved once afterwards.", comment: "Snippet editor, in the box that asks which version of a snippet to keep after it was changed or deleted outside the window.")
                }
                ChipsLayout(spacing: 8) {
                    Button("Keep Mine") { snippets.keepMine() }
                    switch conflict {
                    case .changed: Button("Use the Other Version") { snippets.useSaved() }
                    case .deleted: Button("Discard Mine") { snippets.useSaved() }
                    }
                }
                .buttonStyle(LookButtonStyle())
            }
            .font(.system(size: 13))
            .foregroundStyle(Look.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lookWarningBox()
        }
    }

    /// What is typed, and the warnings about it next to it.
    @ViewBuilder private var typed: some View {
        HStack(spacing: 10) {
            Text("Abbreviation", comment: "Snippet editor: the text that is typed to insert the snippet.")
                .font(.system(size: 13))
                .accessibilityHidden(true)
            TextField(String(localized: "Abbreviation", comment: "Snippet editor: the text that is typed to insert the snippet."), text: field.abbreviation)
                .labelsHidden()
                .font(.system(size: 13, design: .monospaced))
                .autocorrectionDisabled()
                .lookField()
        }
        option(Text("Only at the start of a word"), field.wordStart)
        option(Text("Capital letters must match"), field.exactCase)
        ForEach(Array(snippets.clashes.enumerated()), id: \.offset) { _, found in
            warning(found.clash.message(isRule: found.isRule))
        }
        note(Text("Begin an abbreviation with a sign, as in ;addr. An app that selects a suggestion as you type can use the first Delete on the suggestion.", comment: "Under the snippet editor. “;addr” is an example of an abbreviation; keep it."))
    }

    private func option(_ title: Text, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Toggle(isOn: isOn) { title }
                .labelsHidden()
                .toggleStyle(LookSwitchStyle())
            title
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func text(_ draft: Snippet) -> some View {
        variableMenu
        PlainTextEditor(text: field.text, insertion: insertion,
                        label: String(localized: "Text", comment: "Snippet editor: the text that is inserted."), owner: draft.id)
            .frame(height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .lookOutline(radius: 7, line: Look.strongLine)
        if SnippetApprovalDisplay.mayRunLines(draft.text) {
            warning(String(localized: "Some terminals run each pasted line at once.", comment: "Snippet editor and import: the text has several lines, or takes the clipboard, which may hold several."))
        }
        note(Text("Snippets are kept as plain text on this Mac, also in the backups folder. Do not keep passwords here.", comment: "Under the snippet editor. “backups” is a folder of Dexterity's settings."))
    }

    @ViewBuilder private var inserted: some View {
        Picker("Insert by", selection: field.insert) {
            Text("Automatic", comment: "Snippet editor, how the text is inserted: Dexterity chooses between typing and pasting.").tag(SnippetInsertion.automatic)
            Text("Typing", comment: "Snippet editor, how the text is inserted: as if typed on the keyboard.").tag(SnippetInsertion.type)
            Text("Pasting", comment: "Snippet editor, how the text is inserted: through the clipboard, like Paste.").tag(SnippetInsertion.paste)
        }
        .fixedSize()
        SnippetApps(title: String(localized: "Only in these apps", comment: "Snippet editor: heading of the apps in which alone the snippet is inserted. None: every app."), ids: field.onlyInApps)
        SnippetApps(title: String(localized: "Never in these apps", comment: "Snippet editor: heading of the apps in which the snippet is not inserted."), ids: field.exceptApps)
    }

    private func note(_ text: Text) -> some View {
        text.font(.system(size: 12))
            .foregroundStyle(Look.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String) -> some View {
        WarningLabel(text)
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var variableMenu: some View {
        HStack(spacing: 8) {
            Menu {
                Button(String(localized: "Date", comment: "Snippet editor, variable to insert into the text: today's date.")) { insertion.insert("{date}") }
                Button(String(localized: "Time", comment: "Snippet editor, variable to insert into the text: the current time.")) { insertion.insert("{time}") }
                Button(String(localized: "Clipboard", comment: "Snippet editor, variable to insert into the text: what is on the clipboard.")) { insertion.insert("{clipboard}") }
                Button(String(localized: "Cursor position", comment: "Snippet editor, variable to insert into the text: where the text cursor ends up.")) { insertion.insert("{cursor}") }
                Button(String(localized: "A brace", comment: "Snippet editor, variable to insert into the text: the character {.")) { insertion.insert("{{") }
            } label: {
                Text("Insert Variable")
            }
            .menuStyle(.button)
            .buttonStyle(LookButtonStyle())
            .fixedSize()
            Button {
                showingHelp = true
            } label: {
                Image(systemName: "questionmark.circle").foregroundStyle(Look.accentText)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("About variables"))
            .scaledPopover(isPresented: $showingHelp, arrowEdge: .bottom) { VariableHelp() }
        }
    }

    /// Delete at the left, Revert and Save at the right: always in sight. One row when it fits; in longer languages and a narrow
    /// window, two, never cut off (#41).
    private func bottomBar(_ draft: Snippet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // On a line of its own: beside three buttons a long sentence would have no room.
            if let problem = snippets.problem, snippets.isDirty, !draft.text.isEmpty {
                WarningLabel.failure(problem.message)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    deleteButton(draft)
                    Spacer(minLength: 6)
                    saveButtons
                }
                VStack(alignment: .trailing, spacing: 8) {
                    HStack {
                        deleteButton(draft)
                        Spacer()
                    }
                    saveButtons
                }
            }
        }
    }

    @ViewBuilder private func deleteButton(_ draft: Snippet) -> some View {
        if snippets.original != nil {
            // The list asks, as for the Delete key.
            Button("Delete…", role: .destructive) { snippets.pendingDelete = draft.id }
                .buttonStyle(LookButtonStyle())
        }
    }

    private var saveButtons: some View {
        HStack(spacing: 8) {
            if snippets.isDirty {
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
            Button("Revert") { snippets.useSaved() }
                .buttonStyle(LookButtonStyle())
                .disabled(!snippets.isDirty || snippets.original == nil)
            Button("Save") { snippets.save() }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(LookButtonStyle(kind: .prominent))
                .disabled(!snippets.canSave)
        }
    }
}

/// The variables a text may hold (ADR-0054 point 7).
private struct VariableHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("{date}  {date:yyyy-MM-dd}", Text("Today's date, in your format or the one given.", comment: "Help of the variables of a snippet."))
            row("{time}  {time:HH:mm}", Text("The time now, in your format or the one given.", comment: "Help of the variables of a snippet."))
            row("{clipboard}", Text("The text on the clipboard. It is read only when a snippet with this is inserted.", comment: "Help of the variables of a snippet."))
            row("{cursor}", Text("Where the text cursor ends up.", comment: "Help of the variables of a snippet."))
            row("{{", Text("One brace {.", comment: "Help of the variables of a snippet: two braces write one."))
        }
        .padding(14)
        .frame(width: 320)
    }

    private func row(_ code: String, _ text: Text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: code).font(.callout.monospaced()).textSelection(.enabled)
            text.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One of the two app lists of a snippet.
private struct SnippetApps: View {
    @EnvironmentObject var apps: InstalledApps
    let title: String
    @Binding var ids: [String]?
    @State private var showPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 13))
            ForEach(ids ?? [], id: \.self) { bundleID in
                HStack {
                    AppLabel(bundleID: bundleID)
                    Spacer()
                    Button {
                        remove(bundleID)
                    } label: {
                        Label("Remove \(apps.catalog.displayName(for: bundleID))", systemImage: "minus.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove")
                }
            }
            Button("Add App…") { showPicker = true }
                .buttonStyle(LookButtonStyle())
                .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
                    AppPicker(excluding: Set(ids ?? [])) { bundleID in
                        ids = (ids ?? []) + [bundleID]
                        showPicker = false
                    }
                }
        }
    }

    private func remove(_ bundleID: String) {
        let rest = (ids ?? []).filter { $0 != bundleID }
        ids = rest.isEmpty ? nil : rest
    }
}
