import Foundation

/// What the window says about an abbreviation that gets in the way of another one (ADR-0054 point 4). Pure.
public enum SnippetAbbreviationClash: Hashable, Sendable {
    /// Another snippet or rule has the same abbreviation.
    case same(String)
    /// The same, and this one keeps capitals while the rule does not: this one runs when they match.
    case sameCapitalsDecide(String)
    /// This abbreviation is the start of the other: it fires first and the other is never typed to the end.
    case startOf(String)
    /// The other is the start of this one.
    case startsWith(String)
    /// This abbreviation is the end of the other: the longer one wins.
    case endOf(String)
    /// The other is the end of this one.
    case endsWith(String)

    /// Another owner of an abbreviation: a snippet or a rule that typing runs. `name` as the window shows it.
    public struct Other: Hashable, Sendable {
        public var name: String
        public var abbreviation: String
        public var exactCase: Bool
        public var isRule: Bool

        public init(name: String, abbreviation: String, exactCase: Bool = false, isRule: Bool = false) {
            self.name = name
            self.abbreviation = abbreviation
            self.exactCase = exactCase
            self.isRule = isRule
        }
    }

    /// The clashes of `abbreviation` with the others, in their order. Capital letters count only where both ask for them.
    public static func find(_ abbreviation: String, exactCase: Bool, others: [Other]) -> [(clash: SnippetAbbreviationClash, isRule: Bool)] {
        guard Abbreviation.isValid(abbreviation) else { return [] }
        let mine = Abbreviation.canonical(abbreviation)
        var result: [(clash: SnippetAbbreviationClash, isRule: Bool)] = []
        for other in others where Abbreviation.isValid(other.abbreviation) {
            var a = mine, b = Abbreviation.canonical(other.abbreviation)
            if !(exactCase && other.exactCase) {
                a = a.lowercased()
                b = b.lowercased()
            }
            let clash: SnippetAbbreviationClash
            // Of two abbreviations as long, the matcher takes the one that keeps capitals, before any rule's turn comes.
            if a == b { clash = other.isRule && exactCase && !other.exactCase ? .sameCapitalsDecide(other.name) : .same(other.name) }
            else if b.hasPrefix(a) { clash = .startOf(other.name) }
            else if a.hasPrefix(b) { clash = .startsWith(other.name) }
            else if b.hasSuffix(a) { clash = .endOf(other.name) }
            else if a.hasSuffix(b) { clash = .endsWith(other.name) }
            else { continue }
            result.append((clash, other.isRule))
        }
        return result
    }

    /// The same clash with another name: the caller may find by a key and work out names only for what clashes.
    public func renamed(_ name: (String) -> String) -> SnippetAbbreviationClash {
        switch self {
        case .same(let key): return .same(name(key))
        case .sameCapitalsDecide(let key): return .sameCapitalsDecide(name(key))
        case .startOf(let key): return .startOf(name(key))
        case .startsWith(let key): return .startsWith(name(key))
        case .endOf(let key): return .endOf(name(key))
        case .endsWith(let key): return .endsWith(name(key))
        }
    }

    /// The sentence for the window.
    public func message(isRule: Bool) -> String {
        switch self {
        case .same(let name):
            return isRule
                ? Loc.format("The rule “%@” has the same abbreviation, and the rule wins.", name, comment: "Warning in the snippet editor. %@ is the name of a rule that runs when the same abbreviation is typed. Use the quotation marks of your language.")
                : Loc.format("The snippet “%@” has the same abbreviation. Only one of them is inserted.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet. Use the quotation marks of your language.")
        case .sameCapitalsDecide(let name):
            return Loc.format("The rule “%@” has the same abbreviation. The snippet runs when the capitals match.", name, comment: "Warning in the snippet editor, for a snippet that asks for exact capitals. %@ is the name of a rule that runs when the same abbreviation is typed in any capitals. Use the quotation marks of your language.")
        case .startOf(let name):
            return Loc.format("This abbreviation is the start of the abbreviation of “%@”, which can then never be typed to the end.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .startsWith(let name):
            return Loc.format("The abbreviation of “%@” is the start of this one and fires first.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .endOf(let name):
            return Loc.format("This abbreviation is the end of the abbreviation of “%@”: typing that one inserts that one, not this.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .endsWith(let name):
            return Loc.format("This abbreviation ends with the abbreviation of “%@”: typing this one inserts this one.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        }
    }
}
