import Foundation

/// What the import window needs besides `SnippetTransfer` (ADR-0054 point 10). Pure except `read`, which only reads.
extension SnippetTransfer {
    /// The file's bytes. Its size is looked at first, and no more than the limit is ever read, whatever the file grows to.
    public static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw ImportError.notASnippetFile }
        guard (values.fileSize ?? 0) <= SnippetLimits.maxImportBytes else { throw ImportError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: SnippetLimits.maxImportBytes + 1) ?? Data()
        guard data.count <= SnippetLimits.maxImportBytes else { throw ImportError.tooLarge }
        return data
    }

    /// The columns the window starts with; the user changes them.
    public static func guessColumns(_ rows: [[String]]) -> [Column] {
        let count = rows.prefix(20).map(\.count).max() ?? 0
        let order: [Column]
        switch count {
        case 0: order = []
        case 1: order = [.text]
        case 2: order = [.abbreviation, .text]
        default: order = [.name, .abbreviation, .text]
        }
        return order + Array(repeating: .ignored, count: max(0, count - order.count))
    }

    /// Whether the first row looks like a header: a cell that names a column in English.
    public static func looksLikeHeader(_ rows: [[String]]) -> Bool {
        let words: Set<String> = ["name", "abbreviation", "shortcut", "text", "content", "snippet", "keyword", "label"]
        return (rows.first ?? []).contains { words.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) }
    }
}

/// What the import's preview marks on a snippet: importing approves it, so what could surprise is said before (ADR-0054
/// point 8).
public struct SnippetImportFlags: OptionSet, Hashable, Sendable {
    public var rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Invisible characters, stacked marks, right-to-left text or long runs of blanks, in the text, abbreviation or an app.
    public static let hidden = SnippetImportFlags(rawValue: 1)
    /// The abbreviation mixes alphabets.
    public static let mixed = SnippetImportFlags(rawValue: 2)
    public static let readsClipboard = SnippetImportFlags(rawValue: 4)
    public static let mayRunLines = SnippetImportFlags(rawValue: 8)

    public init(_ snippet: Snippet) {
        let shown = SnippetApprovalDisplay(snippet)
        self.init(rawValue: 0)
        let apps = shown.onlyInApps + shown.exceptApps
        if shown.text.markedHidden || shown.abbreviation.markedHidden || apps.contains(where: \.markedHidden) { insert(.hidden) }
        if shown.mixesAlphabets { insert(.mixed) }
        if shown.readsClipboard { insert(.readsClipboard) }
        if shown.mayRunLines { insert(.mayRunLines) }
    }
}
