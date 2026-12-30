import SwiftUI
import DexterityCore

// Snippets that wait for the user's approval (ADR-0034, ADR-0054 point 8): added or changed outside Dexterity. Each is
// shown in full through `SnippetApprovalDisplay`, never the raw text, so nothing invisible hides.

struct WaitingSnippetsRow: View {
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            WarningSign(symbol: "hand.raised.fill", tint: Look.warningText)
            Text("\(count) snippets wait for your approval", comment: "Row at the top of the snippet list. Plural.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Look.warningText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

struct WaitingSnippetsDetail: View {
    @EnvironmentObject var snippets: SnippetsModel
    @State private var approveAll: [WaitingSnippet]?

    var body: some View {
        let shown = snippets.list.waiting
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let failure = snippets.failure {
                        WarningLabel.failure(failure).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("These snippets have no approval as they are now, so they are not inserted until you approve them. A snippet types into whatever app is in front. Approve only snippets you wrote yourself. If you do not know one, delete it.")
                        .font(.system(size: 13))
                        .foregroundStyle(Look.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(shown) { waiting in
                        WaitingSnippetCard(waiting: waiting, canApprove: true)
                    }
                }
                .padding(EdgeInsets(top: 18, leading: 22, bottom: 16, trailing: 22))
            }
            .background(alignment: .top) {
                Color.clear.frame(height: 18).background(WindowDragArea())
            }
            Rectangle().fill(Look.line).frame(height: 1)
            HStack {
                Spacer()
                Button {
                    approveAll = shown
                } label: {
                    Text("Approve All (\(shown.count))", comment: "Button under the list of waiting rules. The value is how many.")
                }
                .buttonStyle(LookButtonStyle(kind: .prominent))
                .disabled(shown.isEmpty)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        // `presenting:` hands the list that was on screen to the button.
        .confirmationDialog(
            Text("Approve \(approveAll?.count ?? 0) snippets?", comment: "Title of the confirmation. Plural."),
            isPresented: Binding(get: { approveAll != nil }, set: { if !$0 { approveAll = nil } }),
            titleVisibility: .visible,
            presenting: approveAll
        ) { shown in
            Button("Approve All") { snippets.approve(shown) }
        } message: { _ in
            Text("Their texts can then be inserted into any app. Approve only snippets you wrote yourself.")
        }
    }
}

struct WaitingSnippetCard: View {
    @EnvironmentObject var snippets: SnippetsModel
    let waiting: WaitingSnippet
    let canApprove: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: SnippetsModel.title(waiting.snippet))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Look.text)
                .textSelection(.enabled)
            SnippetFullDisplay(snippet: waiting.snippet)
            HStack {
                Spacer()
                // The list asks.
                Button("Delete…", role: .destructive) { snippets.pendingDelete = waiting.snippet.id }
                    .buttonStyle(LookButtonStyle())
                if canApprove {
                    Button("Approve") { snippets.approve([waiting]) }
                        .buttonStyle(LookButtonStyle(kind: .prominent))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lookCard()
    }
}

/// Everything an approval covers, with nothing hidden: the abbreviation, the whole text, where and how.
struct SnippetFullDisplay: View {
    let snippet: Snippet
    @State private var needed: CGFloat?

    static let maxHeight: CGFloat = 240

    var body: some View {
        let shown = SnippetApprovalDisplay(snippet)
        VStack(alignment: .leading, spacing: 6) {
            if !snippet.abbreviation.isEmpty {
                line(Text("Abbreviation", comment: "Snippet editor: the text that is typed to insert the snippet."), shown.abbreviation.text)
                Group {
                    if shown.wordStart {
                        Text("Only at the start of a word.", comment: "Under an abbreviation shown for approval.")
                    } else {
                        Text("Also inside a word.", comment: "Under an abbreviation shown for approval.")
                    }
                    if shown.exactCase {
                        Text("Capital letters must match.", comment: "Under an abbreviation shown for approval.")
                    } else {
                        Text("Capital letters do not matter.", comment: "Under an abbreviation shown for approval.")
                    }
                }
                .font(Look.noteFont)
                .foregroundStyle(Look.quiet)
            }
            if !shown.onlyInApps.isEmpty {
                line(Text("Only in these apps", comment: "Snippet editor: heading of the apps in which alone the snippet is inserted. None: every app."), shown.onlyInApps.map(\.text).joined(separator: "\n"))
            }
            if !shown.exceptApps.isEmpty {
                line(Text("Never in these apps", comment: "Snippet editor: heading of the apps in which the snippet is not inserted."), shown.exceptApps.map(\.text).joined(separator: "\n"))
            }
            HStack {
                Group {
                    switch shown.insert {
                    case .automatic: Text("Inserted by typing or pasting", comment: "Shown for approval: how a snippet is inserted (Automatic).")
                    case .type: Text("Inserted by typing", comment: "Shown for approval: how a snippet is inserted.")
                    case .paste: Text("Inserted by pasting", comment: "Shown for approval: how a snippet is inserted.")
                    }
                }
                Spacer()
                if shown.lines > 1 {
                    Text("\(shown.lines) lines", comment: "Size of a command shown for approval. Plural.")
                }
                Text("\(shown.characters) characters", comment: "Size of a command shown for approval. Plural.")
            }
            .font(Look.noteFont)
            .foregroundStyle(Look.quiet)
            ReadOnlyTextView(text: shown.text.text, wraps: true) { needed = $0 }
                .frame(height: min(needed ?? Self.maxHeight, Self.maxHeight))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            if (needed ?? .infinity) > Self.maxHeight + 1 {
                note("There is more below. Scroll in the box to read all of it.", "arrow.down.to.line")
            }
            SnippetFlagNotes(flags: SnippetImportFlags(snippet))
        }
    }

    private func line(_ label: Text, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            label.font(Look.noteFont.weight(.semibold))
            Text(verbatim: value).font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: LocalizedStringKey, _ symbol: String) -> some View {
        WarningLabel(symbol: symbol) { Text(text) }
            .font(Look.noteFont.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What could surprise in a text, in words.
struct SnippetFlagNotes: View {
    let flags: SnippetImportFlags

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if flags.contains(.hidden) {
                note(Text("It contains invisible characters, stacked marks, right-to-left text, or long runs of spaces, tabs or empty lines. They are shown as ⟨…⟩."), "eye.trianglebadge.exclamationmark")
            }
            if flags.contains(.mixed) {
                note(Text(verbatim: ApprovalDisplay.abbreviationMixesAlphabetsNote), "textformat.abc")
            }
            if flags.contains(.readsClipboard) {
                note(Text("It takes what is on the clipboard when it is inserted.", comment: "Note on a snippet shown before approval: its text uses the clipboard variable."), "doc.on.clipboard")
            }
            if flags.contains(.mayRunLines) {
                note(Text("Some terminals run each pasted line at once.", comment: "Snippet editor and import: the text has several lines, or takes the clipboard, which may hold several."), "terminal")
            }
        }
    }

    private func note(_ text: Text, _ symbol: String) -> some View {
        WarningLabel(symbol: symbol) { text }
            .font(Look.noteFont)
            .fixedSize(horizontal: false, vertical: true)
    }
}
