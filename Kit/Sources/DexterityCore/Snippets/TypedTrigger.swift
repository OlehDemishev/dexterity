import Foundation

/// `Trigger.typedText` (ADR-0054 point 4).
extension Trigger {
    public struct TypedParts: Hashable, Sendable {
        public var text: String
        public var wordStart: Bool
        public var exactCase: Bool

        public var pattern: AbbreviationPattern { AbbreviationPattern(text: text, wordStart: wordStart, exactCase: exactCase) }
    }

    /// The canonical spelling: composed characters, an option left out when it has its usual value.
    public static func typed(_ text: String, wordStart: Bool = true, exactCase: Bool = false) -> Trigger {
        .typedText(text: Abbreviation.canonical(text), wordStart: wordStart ? nil : false, exactCase: exactCase ? true : nil)
    }

    public var typedParts: TypedParts? {
        guard case .typedText(let text, let wordStart, let exactCase) = self else { return nil }
        return TypedParts(text: Abbreviation.canonical(text), wordStart: wordStart ?? true, exactCase: exactCase ?? false)
    }

    /// The abbreviation comes from a file and stands inside quotation marks in a sentence: nothing in it can end them.
    var typedTitle: String {
        guard let parts = typedParts else { return "" }
        return Loc.format("Typing “%@”", ApprovalDisplay.oneLine(parts.text).text, comment: "Trigger: an abbreviation is typed, e.g. Typing “;pause”. %@ is the abbreviation. A noun phrase: it also stands first in the rule sentence. Use the quotation marks of your language.")
    }

    /// The same trigger with another abbreviation or other options (the editor's fields). Others are returned unchanged.
    public func withTyped(text: String? = nil, wordStart: Bool? = nil, exactCase: Bool? = nil) -> Trigger {
        guard let parts = typedParts else { return self }
        return .typed(text ?? parts.text, wordStart: wordStart ?? parts.wordStart, exactCase: exactCase ?? parts.exactCase)
    }
}
