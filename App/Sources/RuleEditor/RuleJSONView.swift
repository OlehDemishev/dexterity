import AppKit
import SwiftUI
import DexterityCore

/// "Show JSON": the rule as it is (or will be) written to the rules file. Read-only; edits go through
/// the editor or the file itself.
struct RuleJSONView: View {
    @Environment(\.dismiss) private var dismiss
    let draft: RuleDraft
    let saved: Rule?
    let state: RuleEditorSession.DraftState

    private var content: (json: String?, note: String) {
        if let rule = draft.rule {
            let note = state.hasUnsavedChanges
                ? String(localized: "With your unsaved changes.", comment: "Above a rule's JSON.")
                : String(localized: "As saved in the rules file.", comment: "Above a rule's JSON.")
            return (RuleJSON.string(for: rule), note)
        }
        if let saved {
            return (RuleJSON.string(for: saved), String(localized: "As saved. Your changes are not complete yet, so they are not shown.", comment: "Above a rule's JSON."))
        }
        return (nil, String(localized: "Choose a trigger and add an action to see the JSON.", comment: "Instead of a rule's JSON."))
    }

    var body: some View {
        let content = content
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "JSON").font(.headline)
            Text(content.note).foregroundStyle(.secondary)
            if let json = content.json {
                ScrollView([.vertical, .horizontal]) {
                    Text(json)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            }
            HStack {
                Spacer()
                if let json = content.json {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(json, forType: .string)
                    }
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 440, idealWidth: 520, minHeight: 300, idealHeight: 420)
    }
}
