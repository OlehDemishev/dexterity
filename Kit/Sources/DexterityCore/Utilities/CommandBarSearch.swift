import Foundation

/// What the Command Bar shows for a query (ADR-0075): names that begin with it, then names with a word that begins with
/// it, then names that hold its letters in order. Within each the given order stays.
public enum CommandBarSearch {
    public static func rank(_ name: String, _ query: String) -> Int? {
        let name = fold(name), query = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if query.isEmpty || name.hasPrefix(query) { return 0 }
        if name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { return 1 }
        if name.contains(query) { return 2 }
        var rest = Substring(query)
        for character in name where character == rest.first { rest.removeFirst() }
        return rest.isEmpty ? 3 : nil
    }

    public static func found<Item>(_ items: [Item], query: String, limit: Int = 50, name: (Item) -> String) -> [Item] {
        let ranked = items.enumerated().compactMap { offset, item in rank(name(item), query).map { (rank: $0, offset: offset, item: item) } }
        return ranked.sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }.prefix(limit).map(\.item)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
