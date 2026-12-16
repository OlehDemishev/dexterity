import Foundation

/// A rule in a rules file that this version cannot read: an unknown trigger, action or tap zone, a typo,
/// or a rule from a newer version (#21, ADR-0030).
///
/// It is never run: it is not in `RuleFile.rules`, so neither the rule index nor any transport sees it.
/// Its JSON is kept as it was and written back when the file is saved, so nothing is lost and the rule
/// works again once a version that understands it reads the file.
public struct UnreadableRule: Hashable, Sendable {
    /// Index in the file's `rules` array when it was read. Saving puts the rule back at this index, or
    /// at the end if the file now has fewer rules.
    public var position: Int
    /// The rule's `name`, if it has a readable one. Written by the user, never keys or script contents.
    public var name: String?
    /// Where decoding failed and why, e.g. `trigger.trackpadTap.zone: unknown value`. Only coding keys
    /// and a fixed description, never a value from the file (ADR-0015).
    public var reason: String
    /// The rule exactly as it was in the file.
    public var json: RawJSON

    public init(position: Int, name: String?, reason: String, json: RawJSON) {
        self.position = position
        self.name = name
        self.reason = reason
        self.json = json
    }

    /// One line for the status and the rule editor: `Rule 3 “Quit”: trigger.trackpadTap.zone: unknown value`.
    public var summary: String {
        let label = name.map { "Rule \(position + 1) “\($0)”" } ?? "Rule \(position + 1)"
        return "\(label): \(reason)"
    }

    /// Reads one element of a rules array: the rule, or what is needed to keep it if it is unreadable.
    struct Slot: Decodable {
        let result: Result<Rule, Error>
        let json: RawJSON

        init(from decoder: Decoder) throws {
            // Any valid JSON value decodes as RawJSON, so a slot itself never fails.
            json = try RawJSON(from: decoder)
            result = Result { try Rule(from: decoder) }
        }
    }

    init(position: Int, json: RawJSON, error: Error, slotPath: [CodingKey]) {
        var name: String?
        if case .object(let object) = json, case .string(let value)? = object["name"] {
            name = value.count > 60 ? String(value.prefix(60)) + "…" : value
        }
        self.init(position: position, name: name, reason: Self.reason(for: error, below: slotPath), json: json)
    }

    /// Coding keys plus a fixed text per kind of error. The error's own description is not used: it can
    /// quote the value from the file, such as a key name or a script.
    static func reason(for error: Error, below slotPath: [CodingKey]) -> String {
        guard let error = error as? DecodingError else { return "unreadable" }
        var path: [CodingKey]
        let what: String
        switch error {
        case .keyNotFound(let key, let c):
            path = c.codingPath + [key]
            what = "missing"
        case .valueNotFound(_, let c):
            path = c.codingPath
            what = "missing value"
        case .typeMismatch(_, let c), .dataCorrupted(let c):
            // A synthesized enum reports an unknown case as a type mismatch at the enum itself.
            path = c.codingPath
            what = "unknown or invalid value"
        @unknown default:
            return "unreadable"
        }
        path = Array(path.dropFirst(min(slotPath.count, path.count)))
        let text = path.map { key in key.intValue.map { "[\($0)]" } ?? key.stringValue }
            .reduce(into: "") { result, part in
                if result.isEmpty || part.hasPrefix("[") { result += part } else { result += "." + part }
            }
        return text.isEmpty ? what : "\(text): \(what)"
    }
}

/// Any JSON value, kept as it was read so it can be written back.
public enum RawJSON: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([RawJSON])
    case object([String: RawJSON])

    public init(from decoder: Decoder) throws {
        if let c = try? decoder.singleValueContainer() {
            if c.decodeNil() { self = .null; return }
            if let v = try? c.decode(Bool.self) { self = .bool(v); return }
            if let v = try? c.decode(Int.self) { self = .int(v); return }
            if let v = try? c.decode(Double.self) { self = .double(v); return }
            if let v = try? c.decode(String.self) { self = .string(v); return }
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
