import SwiftUI
import DexterityCore

// Rules that wait for the user's approval (ADR-0034, #38): rules that run commands, press keys or read typing and were
// added or changed outside Dexterity. One list of all of them, each with the full text of what it would
// run, nothing hidden (`ApprovalDisplay`), and Approve or Delete.

/// The row above the rules that leads to the list.
struct WaitingListRow: View {
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            WarningSign(symbol: "hand.raised.fill", tint: Look.warningText)
            Text("\(count) rules wait for your approval", comment: "Row at the top of the rule list. Plural.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Look.warningText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

/// The mark on a waiting rule in the list.
struct WaitingBadge: View {
    var onSelection = false

    var body: some View {
        Image(systemName: "hand.raised.fill")
            .font(Look.noteFont)
            .foregroundStyle(onSelection ? Look.selectionText : Look.warningText)
            .accessibilityLabel(Text("Waits for your approval"))
            .help(Text("Waits for your approval. It does not run until then."))
    }
}

/// Approvals cannot be kept in the keychain: approvals hold until Dexterity quits. Above the whole window.
struct ApprovalStoreBanner: View {
    let reason: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Approvals cannot be saved on this Mac right now. Rules you approve work until Dexterity quits; after that they wait again.")
                    .fixedSize(horizontal: false, vertical: true)
                Text(reason)
                    .font(Look.noteFont)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
        }
        .padding(10)
        .lookWarningBox()
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }
}

/// The right side while the list of waiting rules is selected.
struct WaitingRulesDetail: View {
    @EnvironmentObject var editor: RuleEditorModel
    @State private var approveAll: [WaitingRule]?
    @State private var confirmDelete: UUID?

    var body: some View {
        let shown = editor.waitingRules
        Group {
            if shown.isEmpty {
                ContentUnavailableView {
                    Label("No Rules Wait for Approval", systemImage: "checkmark.shield")
                } description: {
                    Text("Every rule that runs commands, presses keys or is run by typing was approved.")
                }
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            explanation
                            // Keyed by place in the file and fingerprint (`WaitingRule.id`), never by the rule's id.
                            ForEach(shown) { waiting in
                                WaitingRuleCard(waiting: waiting, canApprove: true) { confirmDelete = waiting.rule.id }
                            }
                        }
                        .padding(EdgeInsets(top: 18, leading: 22, bottom: 16, trailing: 22))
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
                        .help(Text("Approve every rule in this list, as shown"))
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                }
            }
        }
        .frame(minWidth: 360)
        .navigationTitle(Text("Waiting for Approval", comment: "Title of the Rules window while the list of waiting rules is shown."))
        .confirmDeleteRule(id: $confirmDelete)
        // `presenting:` hands the list that was on screen to the button, whatever the dialog does with
        // its binding first.
        .confirmationDialog(
            Text("Approve \(approveAll?.count ?? 0) rules?", comment: "Title of the confirmation. Plural."),
            isPresented: Binding(get: { approveAll != nil }, set: { if !$0 { approveAll = nil } }),
            titleVisibility: .visible,
            presenting: approveAll
        ) { rules in
            Button("Approve All") { editor.approve(rules) }
        } message: { _ in
            Text("They can then run whenever their trigger happens: run commands, press keys, or read what you type to find their abbreviation. Approve only rules you added yourself.")
        }
    }

    private var explanation: some View {
        HStack(alignment: .top, spacing: 10) {
            WarningSign(symbol: "hand.raised.fill")
                .font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text("These rules wait for your approval")
                    .font(.headline)
                Text("They were added or changed outside Dexterity: by another app, a restored backup, a file from another Mac, or an update of Dexterity. They run commands, press keys or are run by typing, so they stay off until you approve them. Approve only rules you added yourself. If you do not know a rule, delete it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One waiting rule: its name, when it runs, everything it would run, and its buttons. Without Approve in
/// the read-only view of one rule, where Review… leads to the list.
struct WaitingRuleCard: View {
    @EnvironmentObject var editor: RuleEditorModel
    let waiting: WaitingRule
    let canApprove: Bool
    let delete: () -> Void

    var body: some View {
        let rule = waiting.rule
        VStack(alignment: .leading, spacing: 8) {
            // An empty name shows as the editor names it ("Untitled rule"), never as a blank line.
            Text(verbatim: VisibleText.make(RuleDraft(rule: rule).displayName(isNew: false)).text)
                .font(.headline)
                .textSelection(.enabled)
            Text(verbatim: VisibleText.make(editor.sentence(RuleDraft(rule: rule)).text).text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if rule.allowExternalRun {
                Label("Links from other apps may run this rule.", systemImage: "link")
                    .font(.callout)
            }
            ForEach(Array(ApprovalDisplay.items(rule).enumerated()), id: \.offset) { _, item in
                ApprovalItemView(item: item)
            }
            HStack {
                Spacer()
                Button("Delete…", role: .destructive, action: delete)
                    .buttonStyle(LookButtonStyle())
                    .help(Text("Remove this rule from the rules file"))
                if canApprove {
                    Button("Approve") { editor.approve([waiting]) }
                        .buttonStyle(LookButtonStyle())
                        .help(Text("Let this rule run as shown"))
                }
            }
        }
        .padding(14)
        .lookCard()
    }
}

/// One action's full text, in a box that scrolls both ways, with what could hide in it said aloud.
private struct ApprovalItemView: View {
    let item: ApprovalDisplay.Item
    /// The height the whole text needs at the box's width, measured by the text view. nil until measured.
    @State private var needed: CGFloat?

    /// The box grows with its text up to this; a taller text scrolls, and a line under the box says so.
    static let maxHeight: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(kind).font(Look.noteFont.weight(.semibold))
                Spacer()
                Group {
                    // The sentences about when it counts are Dexterity's own: their size says nothing.
                    if item.kind != .typingOptions {
                        if item.lines > 1 {
                            Text("\(item.lines) lines", comment: "Size of a command shown for approval. Plural.")
                        }
                        Text("\(item.characters) characters", comment: "Size of a command shown for approval. Plural.")
                    }
                }
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
            }
            // Lines wrap: nothing can hide to the right. Very long texts scroll down; the size is above.
            ReadOnlyTextView(text: item.text, wraps: true) { needed = $0 }
                .frame(height: min(needed ?? Self.maxHeight, Self.maxHeight))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .accessibilityLabel(Text(kind))
            // Not yet measured counts as more: the line never claims that everything is in view.
            if (needed ?? .infinity) > Self.maxHeight + 1 {
                WarningLabel(symbol: "arrow.down.to.line") { Text("There is more below. Scroll in the box to read all of it.") }
                    .font(Look.noteFont.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.mixesAlphabets {
                WarningLabel(item.kind == .abbreviation ? ApprovalDisplay.abbreviationMixesAlphabetsNote : ApprovalDisplay.mixesAlphabetsNote,
                             symbol: "textformat.abc")
                    .font(Look.noteFont)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.hasHiddenCharacters {
                WarningLabel(symbol: "eye.trianglebadge.exclamationmark") {
                    Text("It contains invisible characters, stacked marks, right-to-left text, or long runs of spaces, tabs or empty lines. They are shown as ⟨…⟩.")
                }
                .font(Look.noteFont)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var kind: String {
        switch item.kind {
        case .shell: return String(localized: "Shell command", comment: "Kind of action shown for approval.")
        case .appleScript: return "AppleScript"  // A name, the same in every language.
        case .link: return String(localized: "Opens", comment: "Kind of action shown for approval: a file or a link that is not a web page.")
        case .keys: return String(localized: "Presses keys", comment: "Kind of action shown for approval.")
        case .macro: return String(localized: "Plays a macro", comment: "Kind of action shown for approval: a list of keys, clicks and pauses.")
        case .conditions: return String(localized: "Only while", comment: "Kind of item shown for approval: the conditions of the rule (a variable is, or is not, a value); the rule runs only while all of them hold.")
        case .abbreviation: return String(localized: "Typing this abbreviation", comment: "Kind of item shown for approval: the abbreviation that runs the rule when it is typed.")
        case .typingOptions: return String(localized: "When it counts", comment: "Kind of item shown for approval: under which conditions the typed abbreviation runs the rule.")
        case .layout: return String(localized: "Keyboard layout", comment: "Label of the picker of the action Switch keyboard layout, and the kind of item shown for approval for that action. Use the macOS term.")
        case .variable: return String(localized: "Changes a variable", comment: "Kind of action shown for approval: it sets or switches a variable (a named switch that other rules test).")
        }
    }
}

/// The right side for one waiting rule (ADR-0034): read-only. It can be switched on or off, deleted, or
/// reviewed in the list, where it is approved; it cannot be edited or duplicated, so no draft is ever made
/// from a rule nobody approved.
struct WaitingRuleDetail: View {
    @EnvironmentObject var editor: RuleEditorModel
    let waiting: WaitingRule
    @State private var confirmDelete: UUID?

    var body: some View {
        let id = waiting.rule.id
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    WarningSign(symbol: "hand.raised.fill")
                    Text("This rule waits for your approval and does not run until then. It was added or changed outside Dexterity.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Review…") { editor.selectWaitingList() }
                        .buttonStyle(LookButtonStyle())
                }
                Toggle("Enabled", isOn: Binding(
                    get: { waiting.rule.enabled },
                    set: { editor.setEnabled(id, $0) }
                ))
                .toggleStyle(.switch)
                .tint(Look.accentFill)
                WaitingRuleCard(waiting: waiting, canApprove: false) { confirmDelete = id }
            }
            .padding(EdgeInsets(top: 18, leading: 22, bottom: 16, trailing: 22))
        }
        .frame(minWidth: 360)
        .navigationTitle(Text(verbatim: VisibleText.make(editor.displayName(id)).text))
        .navigationSubtitle(Text("Waits for your approval"))
        .confirmDeleteRule(id: $confirmDelete)
    }
}
