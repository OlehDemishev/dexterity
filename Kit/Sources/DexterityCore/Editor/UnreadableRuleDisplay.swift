import Foundation

/// How the Rules window shows a rule that could not be read (#26, ADR-0030): a title, its JSON (cut if
/// huge, so the window never stutters), and which one to keep selected when the list changes.
public enum UnreadableRuleDisplay {
    /// More than any hand-written rule; a pasted megabyte is cut here.
    public static let maxJSONCharacters = 50_000

    /// The JSON as the window shows it.
    public struct JSONText: Hashable, Sendable {
        public var text: String
        /// Characters in the whole JSON; more than `text` has if it was cut.
        public var totalCharacters: Int
        public var isCut: Bool { text.count < totalCharacters }
    }

    /// "Rule 3 “Quit”", or "Rule 3" if it has no readable name. The name is the user's (ADR-0030).
    public static func title(_ rule: UnreadableRule) -> String {
        rule.name.map { Loc.format("Rule %1$lld “%2$@”", rule.position + 1, $0, comment: "A rule that could not be read: its number in the rules file and the name it has there. Use the quotation marks of your language.") }
            ?? Loc.format("Rule %lld", rule.position + 1, comment: "A rule that could not be read and has no readable name: its number in the rules file.")
    }

    /// The rule's JSON, pretty-printed with sorted keys like the rules file, at most `limit` characters
    /// and cut at the end of a line when it can be. A rule kept as text (a number too large) is shown as
    /// written. nil if neither was kept.
    public static func json(_ rule: UnreadableRule, limit: Int = maxJSONCharacters) -> JSONText? {
        var written = rule.text
        if let json = rule.json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            written = (try? encoder.encode(json)).flatMap { String(data: $0, encoding: .utf8) }
        }
        guard let text = written else { return nil }
        let total = text.count
        guard total > limit else { return JSONText(text: text, totalCharacters: total) }
        var cut = text.prefix(max(limit, 0))
        if let newline = cut.lastIndex(of: "\n"), newline > cut.startIndex {
            cut = cut[..<newline]
        }
        return JSONText(text: String(cut), totalCharacters: total)
    }

    /// The rule to keep selected after the list changed: the same identity if it is still there; else
    /// the only rule with the same content (it moved, e.g. a rule above it was deleted); else none.
    /// Never a different rule: a rule that was fixed, deleted or now has a twin is no longer selected.
    public static func follow(_ selected: UnreadableRuleID?, in rules: [UnreadableRule]) -> UnreadableRuleID? {
        guard let selected else { return nil }
        let ids = rules.map(\.id)
        if ids.contains(selected) { return selected }
        // Rules without kept JSON all share one hash: it cannot tell them apart.
        guard selected.contentHash != UnreadableRule.notKeptHash else { return nil }
        let same = ids.filter { $0.contentHash == selected.contentHash }
        return same.count == 1 ? same[0] : nil
    }
}
