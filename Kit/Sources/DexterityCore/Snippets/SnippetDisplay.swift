import Foundation

/// What a window shows of a snippet that waits for an approval (ADR-0034, ADR-0054 point 8). Every part is made visible on
/// its own (`VisibleText`), so nothing a text holds can pass for another part. Pure, so it is tested.
public struct SnippetApprovalDisplay: Hashable, Sendable {
    /// One line; empty: no abbreviation.
    public var abbreviation: VisibleText.Result
    /// The whole text, every character.
    public var text: VisibleText.Result
    public var lines: Int
    public var characters: Int
    public var onlyInApps: [VisibleText.Result]
    public var exceptApps: [VisibleText.Result]
    public var insert: SnippetInsertion
    public var wordStart: Bool
    public var exactCase: Bool
    /// The abbreviation mixes letters of Latin, Cyrillic or Greek.
    public var mixesAlphabets: Bool
    /// The text asks for the clipboard.
    public var readsClipboard: Bool
    /// Several lines, or the clipboard, which may hold several: a terminal may run each one (some shells run every pasted
    /// line at once).
    public var mayRunLines: Bool

    public init(_ snippet: Snippet) {
        abbreviation = ApprovalDisplay.oneLine(snippet.abbreviation)
        text = VisibleText.make(snippet.text)
        lines = snippet.text.isEmpty ? 0 : snippet.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        characters = snippet.text.unicodeScalars.count
        onlyInApps = (snippet.onlyInApps ?? []).map(ApprovalDisplay.oneLine)
        exceptApps = (snippet.exceptApps ?? []).map(ApprovalDisplay.oneLine)
        insert = snippet.insert
        wordStart = snippet.wordStart
        exactCase = snippet.exactCase
        mixesAlphabets = VariableRules.mixesAlphabets(snippet.abbreviation)
        readsClipboard = SnippetTemplate.readsClipboard(snippet.text)
        mayRunLines = Self.mayRunLines(snippet.text)
    }

    /// Alone, for the editor, which asks at every key and needs nothing else of the text.
    public static func mayRunLines(_ text: String) -> Bool {
        SnippetTemplate.readsClipboard(text) || text.contains(where: \.isNewline)
    }
}

/// A snippet that waits for an approval, with the fingerprint the window shows and sends back with `approveSnippets`.
public struct WaitingSnippet: Codable, Hashable, Sendable, Identifiable {
    public var snippet: Snippet
    public var fingerprint: String
    public var id: String { snippet.id + "/" + fingerprint }

    public init(snippet: Snippet, fingerprint: RuleFingerprint? = nil) {
        self.snippet = snippet
        self.fingerprint = (fingerprint ?? snippet.fingerprint).value
    }
}

/// The snippets as `listSnippets` answers. The texts are the user's: for the app's own windows only (ADR-0015).
public struct SnippetList: Codable, Hashable, Sendable {
    public var snippets: [Snippet]
    public var waiting: [WaitingSnippet]
    /// Entries of snippets.json that cannot be read: kept, never used.
    public var unreadable: Int
    /// Snippets beyond the most that are used: kept, not used.
    public var unused: Int

    public init(snippets: [Snippet], waiting: [WaitingSnippet], unreadable: Int = 0, unused: Int = 0) {
        self.snippets = snippets
        self.waiting = waiting
        self.unreadable = unreadable
        self.unused = unused
    }
}
