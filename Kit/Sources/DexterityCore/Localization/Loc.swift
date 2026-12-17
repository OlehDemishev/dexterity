import Foundation

/// Texts the user sees, in the app's language (#41, ADR-0013).
///
/// The texts of DexterityCore and DexterityEngine live in `Resources/Localizable.xcstrings` of this
/// package; the key is the English text, with `%@`, `%lld` or `%g` (positional, `%1$@`, when there are
/// several) for the values. The app's own texts live in the app's catalog. Both follow the same language:
/// the one macOS chose for the app (the system language, or the app's language in System Settings).
///
/// Every key is a literal (`StaticString`), so `LocalizationTests` can find every key in the sources and
/// compare them with the catalog. Not translated, on purpose: the config and rules files, command
/// summaries (logs and confirmations), logs, the text of a problem report's GitHub issue, and names the
/// user gave to rules.
public enum Loc {
    /// Languages with a complete translation; English is the source.
    public static let languages = ["en", "de", "fr", "uk", "pl", "es", "ru"]

    /// Texts in this language instead of the app's, while `Loc.$override.withValue("de") { … }` runs.
    /// Tests use it to pin a language; it holds for the current task or thread only.
    @TaskLocal public static var override: String?

    /// The language texts are in now.
    public static var language: String { override ?? appLanguage }

    /// The language macOS chose for the app's main bundle, if this catalog has it; English otherwise.
    /// A test runner's main bundle has no localizations, so tests get English whatever the Mac's language.
    public static let appLanguage: String = {
        let available = bundle.localizations.filter { $0 != "Base" }
        return Bundle.preferredLocalizations(from: available, forPreferences: Bundle.main.preferredLocalizations)
            .first ?? "en"
    }()

    /// The catalog's bundle.
    public static var bundle: Bundle { Bundle.module }

    /// One bundle per language folder, so a text can be read in any language, not only the app's.
    private static let bundles: [String: Bundle] = {
        var result: [String: Bundle] = [:]
        for language in bundle.localizations {
            if let path = bundle.path(forResource: language, ofType: "lproj"), let lproj = Bundle(path: path) {
                result[language] = lproj
            }
        }
        return result
    }()

    /// The translation of `key`, or the key itself (the English text) if there is none.
    static func lookup(_ key: String, language: String) -> String {
        guard let lproj = bundles[language] else { return key }
        return lproj.localizedString(forKey: key, value: key, table: nil)
    }

    /// A text without values.
    public static func string(_ key: StaticString, comment: StaticString = "") -> String {
        lookup("\(key)", language: language)
    }

    /// A text with values: `%@` for text, `%lld` for whole numbers (plural forms come from the catalog),
    /// `%g` for other numbers.
    public static func format(_ key: StaticString, _ arguments: CVarArg..., comment: StaticString = "") -> String {
        let language = language
        return String(format: lookup("\(key)", language: language), locale: Locale(identifier: language),
                      arguments: arguments)
    }

    /// A text with text values, cut into pieces so the values can be styled: every piece says which value
    /// it is (an index into `arguments`) or nil for the words around them. Only `%@` and `%n$@`.
    public static func segments(_ key: StaticString, _ arguments: [String], comment: StaticString = "") -> [Segment] {
        split(format: lookup("\(key)", language: language), arguments: arguments)
    }

    public struct Segment: Hashable, Sendable {
        public var text: String
        /// Which value this piece is, or nil for the text around the values.
        public var argument: Int?
    }

    /// `"When %1$@ in %2$@"` with ["a", "b"] → "When ", "a" (0), " in ", "b" (1). `%%` is a percent sign.
    static func split(format: String, arguments: [String]) -> [Segment] {
        var segments: [Segment] = []
        var literal = ""
        var next = 0
        let characters = Array(format)
        var i = 0
        func flush() {
            if !literal.isEmpty { segments.append(Segment(text: literal, argument: nil)) }
            literal = ""
        }
        while i < characters.count {
            guard characters[i] == "%", i + 1 < characters.count else {
                literal.append(characters[i])
                i += 1
                continue
            }
            if characters[i + 1] == "%" {
                literal.append("%")
                i += 2
                continue
            }
            // %@ or %n$@
            var j = i + 1
            var digits = ""
            while j < characters.count, characters[j].isNumber {
                digits.append(characters[j])
                j += 1
            }
            var index = next
            if !digits.isEmpty, j < characters.count, characters[j] == "$", let n = Int(digits) {
                index = n - 1
                j += 1
            } else if !digits.isEmpty {
                // Not a placeholder we know: keep it as text.
                literal.append(characters[i])
                i += 1
                continue
            }
            guard j < characters.count, characters[j] == "@" else {
                literal.append(characters[i])
                i += 1
                continue
            }
            flush()
            if arguments.indices.contains(index) {
                segments.append(Segment(text: arguments[index], argument: index))
            }
            next = index + 1
            i = j + 1
        }
        flush()
        return segments
    }

    /// The locale every formatted value uses: the app's language, never the system's (`Locale.current` is
    /// Russian on a Russian Mac, where Dexterity runs in English). The app sets it as SwiftUI's
    /// `\.locale` too, so `Text` interpolations agree (#42 review).
    public static var locale: Locale { Locale(identifier: language) }

    /// A number as the language writes it: "0.5" in English, "0,5" in German. At most two decimals.
    public static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// A whole number with the language's grouping: "12,345" in English, "12.345" in German.
    public static func integer(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// A whole percentage as the language writes it: "40%" in English, "40 %" in German and French.
    public static func percent(_ value: Int) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// "A, B and C" in the app's language: "A, B und C" in German, never the system's conjunction.
    public static func list(_ items: [String]) -> String {
        items.formatted(.list(type: .and).locale(locale))
    }

    /// The same text in English, for orders and keys that must not depend on the language.
    public static func inEnglish<T>(_ body: () -> T) -> T {
        $override.withValue("en", operation: body)
    }
}
