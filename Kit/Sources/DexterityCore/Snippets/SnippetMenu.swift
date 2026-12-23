import Foundation

/// One snippet of the "Show snippets" panel (#109, ADR-0054 point 9). The text is the user's: it goes to the app's own panel
/// only, never into a log, a status or a report.
public struct SnippetMenuEntry: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var abbreviation: String
    public var text: String

    public init(_ snippet: Snippet) {
        id = snippet.id
        name = snippet.name
        abbreviation = snippet.abbreviation
        text = snippet.text
    }
}

/// What the panel shows. `session` names one opening: a choice or a close of another one does nothing.
public enum SnippetMenuState: Hashable, Sendable {
    case closed
    case open(session: Int, entries: [SnippetMenuEntry])
}

public enum SnippetMenu {
    /// The entries whose name, abbreviation or text holds `query`, in their order; all of them for an empty query. Capital
    /// letters, accents and the width of characters do not matter.
    public static func filter(_ entries: [SnippetMenuEntry], query: String) -> [SnippetMenuEntry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        func holds(_ text: String) -> Bool { text.range(of: query, options: options) != nil }
        return entries.filter { holds($0.name) || holds($0.abbreviation) || holds($0.text) }
    }

    /// The start of a text on one line, nothing hidden in it (`VisibleText`): the second line of a row.
    public static func preview(_ text: String, length: Int = 120) -> String {
        ApprovalDisplay.oneLine(String(text.prefix(length))).text
    }
}
