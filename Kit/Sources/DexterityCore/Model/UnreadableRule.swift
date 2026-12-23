import CryptoKit
import Foundation

/// A rule in a rules file that this version cannot read: an unknown trigger, action or tap zone, a typo,
/// or a rule from a newer version (#21, ADR-0030).
///
/// It is never run: it is not in `RuleFile.rules`, so neither the rule index nor any transport sees it.
/// Its JSON is kept as it was and written back when the file is saved, so nothing is lost and the rule
/// works again once a version that understands it reads the file.
public struct UnreadableRule: Codable, Hashable, Sendable {
    /// Index in the file's `rules` array: where it was read, or, after a save, where it was written
    /// (`RuleFile.unreadableRulesAsSaved`). Saving puts the rule back at this index, or after the last
    /// rule if the file now has fewer rules.
    public var position: Int
    /// The rule's `name`, if it has a readable, non-blank one: one line, at most 60 characters. Written
    /// by the user, never keys or script contents.
    public var name: String?
    /// Where decoding failed and why, e.g. `trigger.trackpadTap.zone: unknown or invalid value`. Only
    /// coding keys and a fixed description, never a value from the file (ADR-0015).
    public var reason: String
    /// The rule exactly as it was in the file. nil only if it holds a number no Swift type can hold
    /// (such as 1e400), or a number or string that is not valid JSON, which the decoder notices only when it reads
    /// that value; `text` is then what is written back.
    public var json: RawJSON? {
        didSet { contentHash = Self.contentHash(of: json, text: text) }
    }
    /// The rule's own text in the file, only when `json` is nil (#137). Both nil, if the text could not be told apart
    /// (`RuleElementTexts`): such a rule is left out when the file is saved, and the backup taken before every save
    /// (ADR-0004) still has it.
    public private(set) var text: String?
    /// `contentHash(of: json, text: text)`, kept because lists compare rules and ask for their `id` all the time and
    /// the JSON may be huge.
    public private(set) var contentHash: String

    public init(position: Int, name: String?, reason: String, json: RawJSON?, text: String? = nil) {
        self.position = position
        self.name = name
        self.reason = reason
        self.json = json
        self.text = text
        contentHash = Self.contentHash(of: json, text: text)
    }

    /// Two rules with the same hash have the same JSON, so the JSON itself is not walked.
    public static func == (a: UnreadableRule, b: UnreadableRule) -> Bool {
        a.position == b.position && a.name == b.name && a.reason == b.reason && a.contentHash == b.contentHash
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(position)
        hasher.combine(contentHash)
    }

    private enum CodingKeys: String, CodingKey { case position, name, reason, json, text }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            position: try c.decode(Int.self, forKey: .position),
            name: try c.decodeIfPresent(String.self, forKey: .name),
            reason: try c.decode(String.self, forKey: .reason),
            // A rule that is JSON `null` stays `.null`; only a missing key means "not kept".
            json: c.contains(.json) ? try c.decode(RawJSON.self, forKey: .json) : nil,
            text: try c.decodeIfPresent(String.self, forKey: .text)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(position, forKey: .position)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(reason, forKey: .reason)
        if let json { try c.encode(json, forKey: .json) }
        try c.encodeIfPresent(text, forKey: .text)
    }

    /// Which unreadable rule a command means (#26). Such a rule may have no id, a broken one, or the
    /// same content as another, so it is named by where it is in the file plus a hash of its content.
    /// A command with an identity that no longer matches the file fails instead of guessing.
    public var id: UnreadableRuleID {
        UnreadableRuleID(position: position, contentHash: contentHash)
    }

    /// `contentHash` of every rule of which neither JSON nor text was kept: it says nothing about the content.
    public static let notKeptHash = "not-kept"

    /// SHA-256 of the rule's JSON with sorted keys, or else of its text, in hex; a fixed word for a rule of
    /// which neither was kept. The same in every process, unlike `Hasher`, so the CLI can send it back.
    public static func contentHash(of json: RawJSON?, text: String? = nil) -> String {
        let data: Data
        if let json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            // Encoding a RawJSON cannot fail: it holds only values JSON can hold.
            data = (try? encoder.encode(json)) ?? Data()
        } else if let text {
            data = Data(text.utf8)
        } else {
            return notKeptHash
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// One line for the status and the rule editor:
    /// `Rule 3 “Quit”: trigger.trackpadTap.zone: unknown or invalid value`.
    public var summary: String {
        let label = name.map { Loc.format("Rule %1$lld “%2$@”", position + 1, $0, comment: "A rule that could not be read: its number in the rules file and the name it has there. Use the quotation marks of your language.") }
            ?? Loc.format("Rule %lld", position + 1, comment: "A rule that could not be read and has no readable name: its number in the rules file.")
        return Loc.format("%1$@: %2$@", label, reason, comment: "Joins a thing and what is wrong with it: “trigger: missing”, “Rule 2: trigger: missing”. Keep the order; French puts a space before the colon.")
    }

    /// Reads one element of a rules array: the rule, or what is needed to keep it if it is unreadable.
    /// Never throws, so one element can never make the whole file unreadable.
    struct Slot: Decodable {
        let result: Result<Rule, Error>
        let json: RawJSON?
        let name: String?

        private enum NameKey: String, CodingKey { case name }

        init(from decoder: Decoder) throws {
            let raw = try? RawJSON(from: decoder)
            json = raw
            name = try? decoder.container(keyedBy: NameKey.self).decodeIfPresent(String.self, forKey: .name)
            result = Result { try Rule(decoding: decoder, raw: raw) }
        }
    }

    init(position: Int, slot: Slot, error: Error, slotPath: [CodingKey], text: String?) {
        var reason = Self.reason(for: error, below: slotPath)
        if slot.json == nil && text == nil {
            reason = Loc.format("%@; holds a number too large to keep, so it is left out when the file is saved", reason, comment: "Why a rule could not be read, with more: %@ is the first problem, e.g. “trigger: missing”.")
        }
        self.init(position: position, name: Self.displayName(slot.name), reason: reason, json: slot.json, text: text)
    }

    /// One line: control characters and newlines become spaces, runs of spaces collapse, blank is no name.
    static func displayName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let words = raw.unicodeScalars
            .map { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) ? " " : String($0) }
            .joined()
            .split(separator: " ", omittingEmptySubsequences: true)
        let name = words.joined(separator: " ")
        guard !name.isEmpty else { return nil }
        return name.count > 60 ? String(name.prefix(60)) + "…" : name
    }

    /// Coding keys plus a fixed text per kind of error. The error's own description is not used: it can
    /// quote the value from the file, such as a key name or a script.
    static func reason(for error: Error, below slotPath: [CodingKey]) -> String {
        guard let error = error as? DecodingError else { return Loc.string("unreadable", comment: "Why a rule could not be read: no more detail is known. Lower case, may follow a key path and a colon.") }
        var path: [CodingKey]
        let what: String
        if case .dataCorrupted(let c) = error, c.debugDescription == Rule.conditionsBesideTheTrigger {
            return Loc.string("conditions: only allowed as {\"trigger\": {\"conditional\": {\"trigger\": …, \"conditions\": […]}}}", comment: "Why a rule could not be read: the word “conditions” (or “condition”, “conditional”) is a key somewhere in the rule where it would be ignored and the rule would run without its conditions. Lower case. Keep the JSON in braces exactly as it is.")
        }
        switch error {
        case .keyNotFound(let key, let c):
            path = c.codingPath + [key]
            what = Loc.string("missing", comment: "Why a rule could not be read: a key is missing. Follows a key path and a colon, e.g. “trigger: missing”. Lower case.")
        case .valueNotFound(_, let c):
            path = c.codingPath
            what = Loc.string("missing value", comment: "Why a rule could not be read: a value is missing (null). Follows a key path and a colon. Lower case.")
        case .typeMismatch(_, let c), .dataCorrupted(let c):
            // A synthesized enum reports an unknown case as a type mismatch at the enum itself.
            path = c.codingPath
            what = Loc.string("unknown or invalid value", comment: "Why a rule could not be read: a value is unknown or invalid. Follows a key path and a colon, e.g. “trigger.trackpadTap.zone: unknown or invalid value”. Lower case.")
        @unknown default:
            return Loc.string("unreadable", comment: "Why a rule could not be read: no more detail is known. Lower case, may follow a key path and a colon.")
        }
        path = Array(path.dropFirst(min(slotPath.count, path.count)))
        let text = path.map { key in key.intValue.map { "[\($0)]" } ?? key.stringValue }
            .reduce(into: "") { result, part in
                if result.isEmpty || part.hasPrefix("[") { result += part } else { result += "." + part }
            }
        return text.isEmpty ? what : Loc.format("%1$@: %2$@", text, what, comment: "Joins a thing and what is wrong with it: “trigger: missing”, “Rule 2: trigger: missing”. Keep the order; French puts a space before the colon.")
    }
}

/// Names one unreadable rule in the rules file as it is now (#26): its index in the file's `rules`
/// array and `UnreadableRule.contentHash(of:)` of its JSON.
public struct UnreadableRuleID: Codable, Hashable, Sendable {
    public var position: Int
    public var contentHash: String

    public init(position: Int, contentHash: String) {
        self.position = position
        self.contentHash = contentHash
    }

    private enum CodingKeys: String, CodingKey { case position, contentHash }

    /// Commands come from outside (MCP), so a position no file can have is refused here: the text of the
    /// confirmation counts from 1, and `Int.max + 1` would crash the app before the user is asked.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = try c.decode(Int.self, forKey: .position)
        contentHash = try c.decode(String.self, forKey: .contentHash)
        guard position >= 0, position < Int.max else {
            throw DecodingError.dataCorruptedError(forKey: .position, in: c, debugDescription: "not a position in a file")
        }
    }
}

/// Any JSON value, kept as it was read so it can be written back.
public enum RawJSON: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    /// Integers above `Int.max`, so they are not rounded through Double.
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([RawJSON])
    case object([String: RawJSON])

    public init(from decoder: Decoder) throws {
        if let c = try? decoder.singleValueContainer() {
            if c.decodeNil() { self = .null; return }
            // A failed attempt throws and is slow, and a broken file may hold a million numbers: the likely kinds first.
            if let v = try? c.decode(Double.self) {
                // A whole number is kept as an integer, so a large one is not rounded.
                if v.rounded() == v {
                    if let whole = try? c.decode(Int.self) { self = .int(whole); return }
                    if let whole = try? c.decode(UInt64.self) { self = .uint(whole); return }
                }
                self = .double(v)
                return
            }
            if let v = try? c.decode(String.self) { self = .string(v); return }
            if let v = try? c.decode(Bool.self) { self = .bool(v); return }
            // Numbers Double refuses but an integer type takes, if there are any.
            if let v = try? c.decode(Int.self) { self = .int(v); return }
            if let v = try? c.decode(UInt64.self) { self = .uint(v); return }
        }
        if var c = try? decoder.unkeyedContainer() {
            var items: [RawJSON] = []
            while !c.isAtEnd { items.append(try c.decode(RawJSON.self)) }
            self = .array(items)
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        var object: [String: RawJSON] = [:]
        for key in c.allKeys { object[key.stringValue] = try c.decode(RawJSON.self, forKey: key) }
        self = .object(object)
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .null:
            var c = encoder.singleValueContainer()
            try c.encodeNil()
        case .bool(let v):
            var c = encoder.singleValueContainer()
            try c.encode(v)
        case .int(let v):
            var c = encoder.singleValueContainer()
            try c.encode(v)
        case .uint(let v):
            var c = encoder.singleValueContainer()
            try c.encode(v)
        case .double(let v):
            var c = encoder.singleValueContainer()
            try c.encode(v)
        case .string(let v):
            var c = encoder.singleValueContainer()
            try c.encode(v)
        case .array(let items):
            var c = encoder.unkeyedContainer()
            for item in items { try c.encode(item) }
        case .object(let object):
            var c = encoder.container(keyedBy: AnyKey.self)
            for (key, value) in object { try c.encode(value, forKey: AnyKey(key)) }
        }
    }

    struct AnyKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
