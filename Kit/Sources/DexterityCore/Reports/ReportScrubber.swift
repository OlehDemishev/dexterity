import Foundation

/// Cleans every piece of text that goes into a problem report (#10, ADR-0015). The issue is public, so
/// this is the last line of defence: the parser already picks only safe fields, and this removes what
/// could still slip through inside them. Losing detail is fine; leaking is not.
///
/// - Newlines, tabs and other control characters become spaces; backticks become quotes, so a value
///   can never break out of the report's code blocks.
/// - The user's own words (user name, full name, computer and host name; `privateWords`) become
///   `<redacted>`, in one pass, so a short name never damages an earlier replacement.
/// - At the first thing that looks like a path (`/Users/…`, `~/…`, `file://…`, `@rpath/…`, `a/b/c`, a
///   backslash) the rest of the value becomes `<path>`: a path can hold spaces, so where it ends is not
///   known, and its tail could name the user's folders.
/// - UUIDs (crash reporter keys, incident and device identifiers) become `<id>`; e-mail addresses `<email>`.
/// - Every value is cut to `maxLength` characters.
public struct ReportScrubber: Sendable {
    /// Words that must never appear in a report, compared without case. Shorter than 3 characters are
    /// ignored: they would match inside ordinary symbol names and hide nothing.
    public let privateWords: [String]
    private let privateWordsPattern: NSRegularExpression?

    public init(privateWords: [String] = []) {
        let words = Set(privateWords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 })
            // Longest first, so "Jane Doe" wins over "Jane" at the same place.
            .sorted { ($0.count, $0) > ($1.count, $1) }
        self.privateWords = words
        privateWordsPattern = words.isEmpty ? nil : try? NSRegularExpression(
            pattern: words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|"),
            options: [.caseInsensitive]
        )
    }

    /// The cleaned text, or nil if nothing is left.
    public func clean(_ value: String?, maxLength: Int = 200) -> String? {
        guard let value, maxLength > 0 else { return nil }
        // Bound the work on a huge value before any pattern runs over it.
        var text = String(value.prefix(max(maxLength, 50) * 4))
        text = String(text.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                return " "
            }
            if scalar == "`" { return "'" }
            return Character(scalar)
        })
        if let privateWordsPattern {
            text = Self.replace(privateWordsPattern, in: text, with: "<redacted>")
        }
        if let start = Self.pathStart(in: text) {
            text = String(text[..<start]) + "<path>"
        }
        text = Self.replace(Self.uuid, in: text, with: "<id>")
        text = Self.replace(Self.email, in: text, with: "<email>")
        // Collapse runs of spaces left by removed control characters.
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.count > maxLength {
            text = maxLength == 1 ? "…" : String(text.prefix(maxLength - 1)) + "…"
        }
        return text.isEmpty ? nil : text
    }

    /// Where the first path-like part of `text` starts, if any. `Trace/BPT trap: 5`, `operator/`,
    /// `-[NSView layout]` and `Foo.bar(_:)` have none.
    static func pathStart(in text: String) -> String.Index? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = path.firstMatch(in: text, range: range),
              let found = Range(match.range, in: text) else { return nil }
        return found.lowerBound
    }

    /// A path begins with:
    /// - a URL scheme for files (`file:`), or a backslash anywhere;
    /// - at the start or after a space or one of `( [ { " ' = : , <`: `/x`, `~/`, `~name/`, `./`,
    ///   `../`, `@rpath/` and friends, `$HOME/`;
    /// - a word followed by `Users/`, `Volumes/`, `home/` or `private/` (any case);
    /// - a word with two or more slashes (`a/b/c`).
    private static let path = try! NSRegularExpression(pattern: #"""
        (?ix)
          file:
        | \\
        | (?: ^ | (?<= [\s(\[{"'=:,<] ) )
          (?: /(?=\S) | ~[A-Za-z0-9._-]*/ | \.{1,2}/ | @[A-Za-z_]+/ | \$[A-Za-z_]+/ )
        | [^\s/]* (?: users | volumes | home | private ) /
        | [^\s/]* / [^\s/]* /
        """#)

    private static let uuid = try! NSRegularExpression(
        pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
    )
    private static let email = try! NSRegularExpression(
        pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"
    )

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: NSRegularExpression.escapedTemplate(for: template)
        )
    }
}
