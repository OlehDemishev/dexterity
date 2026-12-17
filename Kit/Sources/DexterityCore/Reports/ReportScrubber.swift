import Foundation

/// Cleans every piece of text that goes into a problem report (#10, ADR-0015). The issue is public, so
/// this is the last line of defence: the parser already picks only safe fields, and this removes what
/// could still slip through inside them.
///
/// - Newlines, tabs and other control characters become spaces; backticks become quotes, so a value
///   can never break out of the report's code blocks.
/// - Anything that looks like a path (`/Users/…`, `~/…`, `@rpath/a/b`) becomes `<path>`.
/// - UUIDs (crash reporter keys, incident and device identifiers) become `<id>`; e-mail addresses `<email>`.
/// - The user's own words (user name, full name, computer name; `privateWords`) become `<redacted>`.
/// - Every value is cut to `maxLength` characters.
public struct ReportScrubber: Sendable {
    /// Words that must never appear in a report, compared without case. Shorter than 3 characters are
    /// ignored: they would match inside ordinary symbol names and hide nothing.
    public let privateWords: [String]

    public init(privateWords: [String] = []) {
        self.privateWords = privateWords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 }
            // Longest first, so "Jane Doe" is replaced before "Jane".
            .sorted { $0.count > $1.count }
    }

    /// The cleaned text, or nil if nothing is left.
    public func clean(_ value: String?, maxLength: Int = 200) -> String? {
        guard let value else { return nil }
        // Bound the work on a huge value before any pattern runs over it.
        var text = String(value.prefix(maxLength * 4))
        text = String(text.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                return " "
            }
            if scalar == "`" { return "'" }
            return Character(scalar)
        })
        for word in privateWords {
            text = text.replacingOccurrences(of: word, with: "<redacted>", options: [.caseInsensitive])
        }
        text = Self.replace(Self.uuid, in: text, with: "<id>")
        text = Self.replace(Self.email, in: text, with: "<email>")
        text = text
            .split(separator: " ", omittingEmptySubsequences: false)
            .map { Self.looksLikePath($0) ? "<path>" : String($0) }
            .joined(separator: " ")
        // Collapse runs of spaces left by removed control characters.
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.count > maxLength {
            text = String(text.prefix(maxLength - 1)) + "…"
        }
        return text.isEmpty ? nil : text
    }

    /// `Trace/BPT` is kept (one slash, inside a word); `/Users/x`, `~/x`, `./x` and `a/b/c` are not.
    static func looksLikePath(_ token: Substring) -> Bool {
        guard token.contains("/") || token.contains("\\") else { return false }
        if token.contains("\\") { return true }
        if let first = token.first, "/~.@$".contains(first) { return true }
        if token.filter({ $0 == "/" }).count >= 2 { return true }
        if token.lowercased().contains("users/") || token.lowercased().contains("volumes/") { return true }
        return false
    }

    private static let uuid = try! NSRegularExpression(
        pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
    )
    private static let email = try! NSRegularExpression(
        pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"
    )

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template
        )
    }
}
