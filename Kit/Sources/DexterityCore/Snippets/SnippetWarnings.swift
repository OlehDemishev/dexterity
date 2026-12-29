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
    /// This abbreviation is inside the other, not at its start: it fires while the other is being typed.
    case partOf(String)
    /// The other is inside this one.
    case contains(String)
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
        public var wordStart: Bool

        public init(name: String, abbreviation: String, exactCase: Bool = false, isRule: Bool = false, wordStart: Bool = true) {
            self.wordStart = wordStart
            self.name = name
            self.abbreviation = abbreviation
            self.exactCase = exactCase
            self.isRule = isRule
        }
    }

    /// Where `shorter` fires while `longer` is still being typed, as `AbbreviationMatcher` would have it: the place in `longer`
    /// at which it begins, nil when `longer` can be typed to the end. Capitals count as `shorter` asks, a word start too.
    public static func firesInside(_ shorter: AbbreviationPattern, _ longer: AbbreviationPattern) -> Int? {
        let short = Array(Abbreviation.canonical(shorter.text)), long = Array(Abbreviation.canonical(longer.text))
        guard !short.isEmpty, short.count < long.count else { return nil }
        // A longer one in any capitals is typed in other ones as well, unless there are none to differ in.
        if shorter.exactCase, !longer.exactCase, shorter.text.lowercased() != shorter.text.uppercased() { return nil }
        func same(_ a: Character, _ b: Character) -> Bool {
            shorter.exactCase ? a == b : AbbreviationMatcher.fold(a) == AbbreviationMatcher.fold(b)
        }
        return (0..<long.count - short.count).first { start in
            guard zip(short, long[start...]).allSatisfy(same) else { return false }
            guard shorter.wordStart else { return true }
            // At its start the longer one must itself begin a word, or it can be typed inside one.
            return start == 0 ? longer.wordStart : !AbbreviationMatcher.isWord(long[start - 1])
        }
    }

    /// The clashes of `abbreviation` with the others, in their order. Capital letters count only where both ask for them.
    public static func find(_ abbreviation: String, exactCase: Bool, wordStart: Bool = true, others: [Other]) -> [(clash: SnippetAbbreviationClash, isRule: Bool)] {
        guard Abbreviation.isValid(abbreviation) else { return [] }
        let mine = Abbreviation.canonical(abbreviation)
        var result: [(clash: SnippetAbbreviationClash, isRule: Bool)] = []
        for other in others where Abbreviation.isValid(other.abbreviation) {
            var a = mine, b = Abbreviation.canonical(other.abbreviation)
            let own = AbbreviationPattern(text: a, wordStart: wordStart, exactCase: exactCase)
            let their = AbbreviationPattern(text: b, wordStart: other.wordStart, exactCase: other.exactCase)
            if !(exactCase && other.exactCase) {
                a = Abbreviation.folded(a)
                b = Abbreviation.folded(b)
            }
            let clash: SnippetAbbreviationClash
            // Of two abbreviations as long, the matcher takes the one that keeps capitals, before any rule's turn comes.
            if a == b { clash = other.isRule && exactCase && !other.exactCase ? .sameCapitalsDecide(other.name) : .same(other.name) }
            else if let start = firesInside(own, their) { clash = start == 0 ? .startOf(other.name) : .partOf(other.name) }
            else if let start = firesInside(their, own) { clash = start == 0 ? .startsWith(other.name) : .contains(other.name) }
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
        case .partOf(let key): return .partOf(name(key))
        case .contains(let key): return .contains(name(key))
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
        case .partOf(let name):
            return Loc.format("This abbreviation is part of the abbreviation of “%@”, which can then never be typed to the end.", name, comment: "Warning about abbreviations: this one is found in the middle of the other, so it fires while the other is typed. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .contains(let name):
            return Loc.format("The abbreviation of “%@” is part of this one and fires first.", name, comment: "Warning about abbreviations: the other one is found in the middle of this one, so it fires while this one is typed. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .endOf(let name) where isRule:
            return Loc.format("This abbreviation is the end of the abbreviation of “%@”: typing that one runs only that rule.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of another such rule whose longer abbreviation ends with this one. Use the quotation marks of your language.")
        case .endOf(let name):
            return Loc.format("This abbreviation is the end of the abbreviation of “%@”: typing that one inserts that one, not this.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .endsWith(let name):
            return Loc.format("This abbreviation ends with the abbreviation of “%@”: typing this one inserts this one.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        }
    }
}
