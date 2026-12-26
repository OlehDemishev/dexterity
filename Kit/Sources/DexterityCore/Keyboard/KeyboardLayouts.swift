import Foundation

/// "Switch keyboard layout" (#110, ADR-0055): what a rule asks for, and what the lists of layouts hold. Pure. A layout is named
/// by its input source id; which layouts are used is never logged, counted or reported (ADR-0055 point 9).
public enum KeyboardLayoutTarget: Hashable, Sendable {
    /// A chosen layout, by its input source id.
    case chosen(id: String)
    /// The one after the present one in the list macOS has, wrapping around.
    case next
    /// The one that was selected before the present one.
    case previous

    public static let maxIDLength = 255

    /// Whether it can be written to a rules file and read back: a chosen layout has an id.
    public var isStorable: Bool {
        if case .chosen(let id) = self { return !id.isEmpty && id.count <= Self.maxIDLength }
        return true
    }
}

extension KeyboardLayoutTarget: Codable {
    /// `{"to":"next"}`, `{"to":"previous"}` or `{"id":"com.apple.keylayout.US"}`: exactly one of the two keys, else the rule is
    /// unreadable.
    private enum Key: String, CodingKey { case to, id }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch (c.contains(.to), c.contains(.id)) {
        case (true, false):
            switch try c.decode(String.self, forKey: .to) {
            case "next": self = .next
            case "previous": self = .previous
            default: throw DecodingError.dataCorruptedError(forKey: .to, in: c, debugDescription: "Unknown direction")
            }
        case (false, true):
            let id = try c.decode(String.self, forKey: .id)
            guard KeyboardLayoutTarget.chosen(id: id).isStorable else {
                throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "A layout id is empty or too long")
            }
            self = .chosen(id: id)
        default:
            throw DecodingError.dataCorruptedError(forKey: .to, in: c, debugDescription: "Expected one of to and id")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .chosen(let id): try c.encode(id, forKey: .id)
        case .next: try c.encode("next", forKey: .to)
        case .previous: try c.encode("previous", forKey: .to)
        }
    }
}

/// A keyboard input source that is switched on and can be selected.
public struct KeyboardLayoutInfo: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// The name macOS shows for it.
    public var name: String
    /// An input method that composes text (Chinese, Japanese, Korean, …), not a plain layout.
    public var composes: Bool
    /// The first language macOS gives for the source ("de", "zh-Hans"), if any.
    public var language: String?

    public init(id: String, name: String, composes: Bool = false, language: String? = nil) {
        self.id = id
        self.name = name
        self.composes = composes
        self.language = language
    }

    /// The name of the label at the text cursor (ADR-0055 point 6): "DE", "UK". From the language if there is one, else from the
    /// name; at most 3 characters and never empty.
    public var shortName: String {
        let code = (language ?? "").prefix { $0 != "-" && $0 != "_" }
        if (2...3).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isLetter }) { return code.uppercased() }
        let letters = name.filter { $0.isLetter || $0.isNumber }
        let source = letters.isEmpty ? name.filter { !$0.isWhitespace } : letters
        // Upper-casing can make a text longer ("ß"), so it is cut afterwards.
        let short = String(source.prefix(2).uppercased().prefix(3))
        return short.isEmpty ? "?" : short
    }
}

/// The layout selected now and the one before it, as seen from the changes of the input source. In memory only.
public struct KeyboardLayoutHistory: Equatable, Sendable {
    public private(set) var current: String?
    /// nil until a change was seen: "previous" then has nowhere to go.
    public private(set) var previous: String?

    public init() {}

    /// The selected source is `id` now. A nil (unknown) changes nothing.
    public mutating func note(_ id: String?) {
        guard let id, id != current else { return }
        if current != nil { previous = current }
        current = id
    }

    /// The id the next one after `current` in `list` has, wrapping; the first if `current` is not in it; nil if the list offers no
    /// other one.
    public static func next(after current: String?, in list: [KeyboardLayoutInfo]) -> String? {
        guard !list.isEmpty else { return nil }
        let index = list.firstIndex { $0.id == current }.map { ($0 + 1) % list.count } ?? 0
        return list[index].id == current ? nil : list[index].id
    }
}
