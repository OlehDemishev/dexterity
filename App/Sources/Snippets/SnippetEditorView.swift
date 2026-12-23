import SwiftUI
import DexterityCore

/// The editor of one snippet. A waiting one is read only (ADR-0034): it is approved or deleted in the list of waiting
/// snippets.
struct SnippetEditorView: View {
    @EnvironmentObject var snippets: SnippetsModel
    @State private var insertion = TextInsertion()
    @State private var confirmDelete = false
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
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text("This snippet waits for your approval and is not inserted until then.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Review…") { snippets.request(.waiting) }
                }
                ForEach(snippets.list.waiting.filter { $0.snippet.id == snippet.id }) { entry in
                    WaitingSnippetCard(waiting: entry, canApprove: false)
                }
            }
            .padding(16)
        }
    }

    private var field: Binding<Snippet> {
        Binding(get: { snippets.draft ?? Snippet(text: "") }, set: { snippets.draft = $0 })
    }

    private func editor(_ draft: Snippet) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    banners
                    fields(draft)
                }
                .padding(16)
            }
            Divider()
            buttons(draft)
        }
    }

    @ViewBuilder private var banners: some View {
        if let failure = snippets.failure {
            Label { Text(verbatim: failure) } icon: { Image(systemName: "exclamationmark.octagon.fill") }
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let conflict = snippets.conflict {
            VStack(alignment: .leading, spacing: 6) {
                switch conflict {
                case .changed:
                    Text("This snippet was changed outside this window. Choose which version to keep before you save.", comment: "Snippet editor: the snippets file changed while the snippet was edited.")
                case .deleted:
                    Text("This snippet was deleted outside this window.", comment: "Snippet editor: the snippets file changed while the snippet was edited.")
                }
                // Only where that is so: a version Dexterity saved itself (an import) stays approved.
                if conflict == .deleted || snippets.draft.map({ snippets.isWaiting($0.id) }) == true {
                    Text("A version you keep has to be approved once afterwards.", comment: "Snippet editor, in the box that asks which version of a snippet to keep after it was changed or deleted outside the window.")
                }
                HStack {
                    Button("Keep Mine") { snippets.keepMine() }
                    switch conflict {
                    case .changed: Button("Use the Other Version") { snippets.useSaved() }
                    case .deleted: Button("Discard Mine") { snippets.useSaved() }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder private func fields(_ draft: Snippet) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                Text("Name").gridColumnAlignment(.trailing)
                TextField("Name", text: field.name).labelsHidden()
            }
            GridRow {
                Text("Abbreviation", comment: "Snippet editor: the text that is typed to insert the snippet.")
                TextField(String(localized: "Abbreviation", comment: "Snippet editor: the text that is typed to insert the snippet."), text: field.abbreviation)
                    .labelsHidden()
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
            }
        }
        // Each warning next to what it is about, so it is seen without scrolling to the end.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(snippets.clashes.enumerated()), id: \.offset) { _, found in
                warning(found.clash.message(isRule: found.isRule))
            }
            note(Text("Begin an abbreviation with a sign, as in ;addr. An app that selects a suggestion as you type can use the first Delete on the suggestion.", comment: "Under the snippet editor. “;addr” is an example of an abbreviation; keep it."))
        }
        HStack {
            Text("Text", comment: "Snippet editor: the text that is inserted.")
            Spacer()
            variableMenu
        }
        PlainTextEditor(text: field.text, insertion: insertion,
                        label: String(localized: "Text", comment: "Snippet editor: the text that is inserted."))
            .frame(minHeight: 100, idealHeight: 120)
        VStack(alignment: .leading, spacing: 6) {
            if SnippetApprovalDisplay.mayRunLines(draft.text) {
                warning(String(localized: "Some terminals run each pasted line at once.", comment: "Snippet editor and import: the text has several lines, or takes the clipboard, which may hold several."))
            }
            note(Text("Snippets are kept as plain text on this Mac, also in the backups folder. Do not keep passwords here.", comment: "Under the snippet editor. “backups” is a folder of Dexterity's settings."))
        }
        Picker("Insert by", selection: field.insert) {
            Text("Automatic", comment: "Snippet editor, how the text is inserted: Dexterity chooses between typing and pasting.").tag(SnippetInsertion.automatic)
            Text("Typing", comment: "Snippet editor, how the text is inserted: as if typed on the keyboard.").tag(SnippetInsertion.type)
            Text("Pasting", comment: "Snippet editor, how the text is inserted: through the clipboard, like Paste.").tag(SnippetInsertion.paste)
        }
        .fixedSize()
        Toggle("Only at the start of a word", isOn: field.wordStart)
        Toggle("Capital letters must match", isOn: field.exactCase)
        Toggle("Enabled", isOn: field.enabled)
        SnippetApps(title: String(localized: "Only in these apps", comment: "Snippet editor: heading of the apps in which alone the snippet is inserted. None: every app."), ids: field.onlyInApps)
        SnippetApps(title: String(localized: "Never in these apps", comment: "Snippet editor: heading of the apps in which the snippet is not inserted."), ids: field.exceptApps)
    }

    private func note(_ text: Text) -> some View {
        text.font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var variableMenu: some View {
        HStack {
            Menu {
                Button(String(localized: "Date", comment: "Snippet editor, variable to insert into the text: today's date.")) { insertion.insert("{date}") }
                Button(String(localized: "Time", comment: "Snippet editor, variable to insert into the text: the current time.")) { insertion.insert("{time}") }
                Button(String(localized: "Clipboard", comment: "Snippet editor, variable to insert into the text: what is on the clipboard.")) { insertion.insert("{clipboard}") }
                Button(String(localized: "Cursor position", comment: "Snippet editor, variable to insert into the text: where the text cursor ends up.")) { insertion.insert("{cursor}") }
                Button(String(localized: "A brace", comment: "Snippet editor, variable to insert into the text: the character {.")) { insertion.insert("{{") }
            } label: {
                Text("Insert Variable")
            }
            .fixedSize()
            Button {
                showingHelp = true
            } label: {
                Image(systemName: "questionmark.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("About variables"))
            .popover(isPresented: $showingHelp, arrowEdge: .bottom) { VariableHelp() }
        }
    }

    private func buttons(_ draft: Snippet) -> some View {
        HStack {
            if snippets.original != nil {
                Button("Delete…", role: .destructive) { confirmDelete = true }
            }
            Spacer()
            if let problem = snippets.problem, snippets.isDirty, !draft.text.isEmpty {
                Text(verbatim: problem.message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Revert") { snippets.useSaved() }
                .disabled(!snippets.isDirty || snippets.original == nil)
            Button("Save") { snippets.save() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!snippets.canSave)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .confirmationDialog(
            Text("Delete this snippet?", comment: "Title of the confirmation."),
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { snippets.delete(draft.id) }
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
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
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
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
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
