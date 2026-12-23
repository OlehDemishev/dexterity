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
    /// The entries prepared for a search: each one's name, abbreviation and text folded once (capital letters, accents and
    /// the width of characters do not matter), so that a key in the search field only compares bytes. 5,000 long texts
    /// take too long to fold for every key.
    public struct Search: Sendable {
        public let entries: [SnippetMenuEntry]
        private let folded: [[UInt8]]

        public init(_ entries: [SnippetMenuEntry]) {
            self.entries = entries
            // The zero byte keeps a match from reaching from one part into the next.
            folded = entries.map { Array([$0.name, $0.abbreviation, $0.text].map(Self.fold).joined(separator: "\0").utf8) }
        }

        private static func fold(_ text: String) -> String {
            // Lowercased, not case-folded: folding turns "ß" into "ss", and "grus" would find "Gruß".
            text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
                .precomposedStringWithCanonicalMapping
        }

        /// The places in `entries` of those that hold `query`; all of them for an empty one.
        public func matches(_ query: String) -> [Int] {
            let needle = Array(Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines)).utf8)
            guard !needle.isEmpty else { return Array(entries.indices) }
            return folded.indices.filter { index in
                folded[index].withUnsafeBytes { hay in
                    needle.withUnsafeBytes { memmem(hay.baseAddress, hay.count, $0.baseAddress, $0.count) != nil }
                }
            }
        }

        public func filter(_ query: String) -> [SnippetMenuEntry] { matches(query).map { entries[$0] } }
    }

    /// The entries whose name, abbreviation or text holds `query`, in their order; all of them for an empty query.
    public static func filter(_ entries: [SnippetMenuEntry], query: String) -> [SnippetMenuEntry] {
        Search(entries).filter(query)
    }

    /// The start of a text on one line, nothing hidden in it (`VisibleText`): the second line of a row. "…" says it was cut.
    public static func preview(_ text: String, length: Int = 120) -> String {
        let end = text.index(text.startIndex, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
        let shown = ApprovalDisplay.oneLine(String(text[..<end])).text
        return end == text.endIndex ? shown : shown + "…"
    }
}
