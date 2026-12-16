import Foundation

/// Search used by every picker of the rule editor (#6): triggers, actions, apps.
///
/// A query matches when every word of it is the start of some word of the entry's title or keywords,
/// ignoring case and diacritics. "4 tap" finds "4-finger tap", "win left" finds "Window: Left half".
/// An empty query matches everything.
public enum CatalogSearch {
    public static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    public static func matches(_ query: String, title: String, keywords: [String] = []) -> Bool {
        let wanted = words(query)
        guard !wanted.isEmpty else { return true }
        let have = words(([title] + keywords).joined(separator: " "))
        return wanted.allSatisfy { word in have.contains { $0.hasPrefix(word) } }
    }
}
