import Foundation

/// An abbreviation (ADR-0054 point 4): 2 to 32 characters without spaces. Characters are grapheme clusters, so an accented
/// letter or an emoji counts once, as one press of Delete removes it.
public enum Abbreviation {
    public static let lengthRange = 2...32

    public enum Problem: Hashable, Sendable {
        case tooShort, tooLong, hasSpaces, hiddenCharacters

        public var message: String {
            switch self {
            case .tooShort, .tooLong:
                return Loc.format("An abbreviation has %1$lld to %2$lld characters.", lengthRange.lowerBound, lengthRange.upperBound, comment: "Why an abbreviation (text that is typed to run a rule or insert a snippet) cannot be used. %1$lld and %2$lld are numbers (2 and 32).")
            case .hasSpaces:
                return Loc.string("An abbreviation has no spaces.", comment: "Why an abbreviation (text that is typed to run a rule or insert a snippet) cannot be used: it holds a space, a tab or a line break.")
            case .hiddenCharacters:
                return Loc.string("An abbreviation has no invisible or control characters.", comment: "Why an abbreviation (text that is typed to run a rule or insert a snippet) cannot be used.")
            }
        }
    }

    /// The one spelling an abbreviation is compared, matched and fingerprinted in: composed characters (NFC), as a keyboard
    /// types them.
    public static func canonical(_ text: String) -> String { text.precomposedStringWithCanonicalMapping }

    /// The spelling in which abbreviations that ignore capitals are the same, letter by letter as the matcher compares them
    /// (`String.lowercased()` writes a last Σ as ς, the matcher as σ).
    public static func folded(_ text: String) -> String { String(canonical(text).map(AbbreviationMatcher.fold)) }

    public static func problem(_ text: String) -> Problem? {
        let text = canonical(text)
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace { return .hasSpaces }
            switch scalar.properties.generalCategory {
            case .control, .privateUse, .surrogate, .unassigned, .lineSeparator, .paragraphSeparator: return .hiddenCharacters
            // The joiner inside an emoji stays; other format characters (bidi, zero width space) are not typed text.
            case .format where scalar.value != 0x200D && !(0xE0020...0xE007F).contains(scalar.value): return .hiddenCharacters
            default: continue
            }
        }
        let count = text.count
        if count < lengthRange.lowerBound { return .tooShort }
        if count > lengthRange.upperBound { return .tooLong }
        return nil
    }

    public static func isValid(_ text: String) -> Bool { problem(text) == nil }
}
