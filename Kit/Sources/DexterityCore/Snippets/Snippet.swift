import Foundation

/// How a snippet's text reaches the app (ADR-0054 point 6).
public enum SnippetInsertion: String, Codable, CaseIterable, Hashable, Sendable {
    /// One line of up to `SnippetLimits.automaticTypedLength` characters is typed, everything else pasted.
    case automatic
    /// Typed as text. A text with several lines or other control characters is still pasted, so typing never presses Return.
    case type
    case paste
}

public enum SnippetLimits {
    public static let automaticTypedLength = 200
    /// The longest text that is typed, also with `insert: type`, in UTF-16 units (an emoji is several); a longer one is pasted.
    public static let maxTypedLength = 2_000
    public static let maxNameLength = 100
    /// Characters of a snippet's text.
    public static let maxTextLength = 20_000
    /// The most snippets used from the file, and imported at once (ADR-0054 point 10).
    public static let maxSnippets = 5_000
    /// The most columns a CSV file may have. A file with thousands of them would freeze the window that draws them.
    public static let maxImportColumns = 20
    /// The largest file that is imported.
    public static let maxImportBytes = 5 * 1024 * 1024
}

/// Why a snippet cannot be used. Fixed words, never a value of the snippet (ADR-0015).
public enum SnippetProblem: String, Error, Hashable, Sendable {
    case id = "id: not a UUID"
    case duplicateID = "id: used by an earlier snippet"
    case name = "name: too long or holds control characters"
    case abbreviation = "abbreviation: needs 2 to 32 characters without spaces, or must be empty"
    case textEmpty = "text: empty"
    case textTooLong = "text: more than 20000 characters"

    /// In the app's language, for a save that is refused.
    public var message: String {
        switch self {
        case .id, .duplicateID:
            return Loc.string("This snippet cannot be saved: its identifier is not usable.", comment: "Error when saving a snippet (a text that typing an abbreviation inserts).")
        case .name:
            return Loc.format("A snippet's name has at most %lld characters, on one line.", SnippetLimits.maxNameLength, comment: "Error when saving a snippet. %lld is a number (100).")
        case .abbreviation:
            return Loc.format("The abbreviation must have %1$lld to %2$lld characters without spaces, or be empty.", Abbreviation.lengthRange.lowerBound, Abbreviation.lengthRange.upperBound, comment: "Error when saving a snippet (a text that typing an abbreviation inserts). %1$lld and %2$lld are numbers (2 and 32).")
        case .textEmpty:
            return Loc.string("A snippet needs a text.", comment: "Error when saving a snippet whose text is empty.")
        case .textTooLong:
            return Loc.format("A snippet's text has at most %lld characters.", SnippetLimits.maxTextLength, comment: "Error when saving a snippet. %lld is a number (20000).")
        }
    }
}

/// One snippet (ADR-0054 point 5), an entry of `snippets.json`. Its text is the user's: never logged, shown in a status or
/// put into a report (ADR-0015).
public struct Snippet: Codable, Hashable, Identifiable, Sendable {
    /// A UUID, as `UUID().uuidString` writes it.
    public var id: String
    public var name: String
    /// Empty: in the search menu only.
    public var abbreviation: String
    public var text: String
    public var enabled: Bool
    public var onlyInApps: [String]?
    public var exceptApps: [String]?
    public var insert: SnippetInsertion
    public var wordStart: Bool
    public var exactCase: Bool

    public init(id: String = UUID().uuidString, name: String = "", abbreviation: String = "", text: String,
                enabled: Bool = true, onlyInApps: [String]? = nil, exceptApps: [String]? = nil,
                insert: SnippetInsertion = .automatic, wordStart: Bool = true, exactCase: Bool = false) {
        self.id = id
        self.name = name
        self.abbreviation = abbreviation
        self.text = text
        self.enabled = enabled
        self.onlyInApps = onlyInApps
        self.exceptApps = exceptApps
        self.insert = insert
        self.wordStart = wordStart
        self.exactCase = exactCase
    }

    /// A decoder with this in its `userInfo` gives an entry without an id a new one.
    static let newIDsKey = CodingUserInfoKey(rawValue: "dexterity.snippet-new-ids")!

    private enum CodingKeys: String, CodingKey {
        case id, name, abbreviation, text, enabled, onlyInApps, exceptApps, insert, wordStart, exactCase
    }

    /// Lenient for a file written by hand: only `text` is needed. A value of the wrong kind or an unknown way to insert makes the snippet unreadable, never something else.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Without an id the place in the file gives one, the same at every read, so a row in a list stays the same row. An
        // import asks for a new one instead: the places of two files say nothing about their snippets being the same.
        id = try c.decodeIfPresent(String.self, forKey: .id)
            ?? (decoder.userInfo[Snippet.newIDsKey] != nil ? UUID().uuidString
                : Snippet.id(at: decoder.codingPath.last?.intValue ?? 0))
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        abbreviation = try c.decodeIfPresent(String.self, forKey: .abbreviation) ?? ""
        text = try c.decode(String.self, forKey: .text)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        onlyInApps = try c.decodeIfPresent([String].self, forKey: .onlyInApps)
        exceptApps = try c.decodeIfPresent([String].self, forKey: .exceptApps)
        insert = try c.decodeIfPresent(SnippetInsertion.self, forKey: .insert) ?? .automatic
        wordStart = try c.decodeIfPresent(Bool.self, forKey: .wordStart) ?? true
        exactCase = try c.decodeIfPresent(Bool.self, forKey: .exactCase) ?? false
        if let problem { throw problem }
    }

    /// The id of an entry that has none, from its place.
    static func id(at place: Int) -> String {
        String(format: "00000000-0000-4000-8000-%012llX", UInt64(max(0, place)))
    }

    public var problem: SnippetProblem? {
        if UUID(uuidString: id)?.uuidString != id { return .id }
        if name.count > SnippetLimits.maxNameLength
            || name.unicodeScalars.contains(where: { OwnShape.isHiddenOrControl($0) && $0.value != 0x200D }) { return .name }
        if !abbreviation.isEmpty, !Abbreviation.isValid(abbreviation) { return .abbreviation }
        if text.isEmpty { return .textEmpty }
        // The bytes first: counting the characters of 5,000 long texts is slow.
        if text.utf8.count > SnippetLimits.maxTextLength, text.count > SnippetLimits.maxTextLength { return .textTooLong }
        return nil
    }

    /// Character for character as they are written. Swift's own `==` takes different spellings of a character for the same one
    /// (U+037E, the Greek question mark, for a semicolon): a text changed that way would pass for the approved one
    /// (`SnippetFingerprints`, a reload).
    public static func == (a: Snippet, b: Snippet) -> Bool {
        func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
        func same(_ a: [String]?, _ b: [String]?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return a.elementsEqual(b, by: same)
        }
        return a.enabled == b.enabled && a.insert == b.insert && a.wordStart == b.wordStart && a.exactCase == b.exactCase
            && same(a.id, b.id) && same(a.abbreviation, b.abbreviation) && same(a.name, b.name) && same(a.text, b.text)
            && same(a.onlyInApps, b.onlyInApps) && same(a.exceptApps, b.exceptApps)
    }

    /// The same app rule as a rule's (`Rule.appliesToApp`).
    public func appliesToApp(_ bundleID: String?) -> Bool {
        if let only = onlyInApps, !only.isEmpty {
            guard let bundleID, only.contains(bundleID) else { return false }
        }
        if let except = exceptApps, let bundleID, except.contains(bundleID) { return false }
        return true
    }

    /// Typing can run it: on, and with an abbreviation.
    public var isArmable: Bool { enabled && !abbreviation.isEmpty && problem == nil }

    public var pattern: AbbreviationPattern {
        AbbreviationPattern(text: abbreviation, wordStart: wordStart, exactCase: exactCase)
    }
}

/// A snippet in `snippets.json` that this version cannot read or use: kept as it was and written back, never used (ADR-0030).
public struct UnreadableSnippet: Hashable, Sendable, Codable {
    /// Its place in the file's `snippets` array when it was read.
    public var position: Int
    /// A fixed description (`SnippetProblem`), never a value from the file.
    public var reason: String
    public var json: RawJSON?

    public init(position: Int, reason: String, json: RawJSON?) {
        self.position = position
        self.reason = reason
        self.json = json
    }
}

/// snippets.json (ADR-0054 point 5), read entry by entry like shapes.json: one that cannot be read, or repeats an earlier
/// one's id, goes to `unreadable` and is written back unchanged. A file that is not JSON, not an object or whose
/// `snippets` is not an array fails as a whole and is moved aside.
public struct SnippetFile: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var snippets: [Snippet]
    public var unreadable: [UnreadableSnippet]

    public init(schemaVersion: Int = ConfigSchema.currentVersion, snippets: [Snippet] = [], unreadable: [UnreadableSnippet] = []) {
        self.schemaVersion = schemaVersion
        self.snippets = snippets
        self.unreadable = unreadable
    }

    /// The snippets that are used; the rest are kept and not used.
    public var used: ArraySlice<Snippet> { snippets.prefix(SnippetLimits.maxSnippets) }
    public var unusedCount: Int { max(0, snippets.count - SnippetLimits.maxSnippets) }

    private enum CodingKeys: String, CodingKey { case schemaVersion, snippets }

    private struct Slot: Decodable {
        var json: RawJSON?
        var result: Result<Snippet, Error>

        init(from decoder: Decoder) throws {
            json = try? RawJSON(from: decoder)
            result = Result { try Snippet(from: decoder) }
        }

        var writtenID: String? {
            guard case .object(let object)? = json, case .string(let id)? = object["id"] else { return nil }
            return id
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        snippets = []
        unreadable = []
        guard c.contains(.snippets), try !c.decodeNil(forKey: .snippets) else { return }
        var list = try c.nestedUnkeyedContainer(forKey: .snippets)
        var slots: [Slot] = []
        while !list.isAtEnd { slots.append(try list.decode(Slot.self)) }
        // The ids written in the file: one made up from a place never takes one of them (entries move when saved).
        let written = Set(slots.compactMap(\.writtenID))
        let givesNewIDs = decoder.userInfo[Snippet.newIDsKey] != nil
        var seen = Set<String>()
        for (position, slot) in slots.enumerated() {
            var result = slot.result
            if !givesNewIDs, slot.writtenID == nil, case .success(var snippet) = result {
                var place = position
                while written.contains(snippet.id) || seen.contains(snippet.id) {
                    place += 1
                    snippet.id = Snippet.id(at: place)
                }
                result = .success(snippet)
            }
            switch result {
            case .success(let snippet) where seen.contains(snippet.id):
                unreadable.append(UnreadableSnippet(position: position, reason: SnippetProblem.duplicateID.rawValue, json: slot.json))
            case .success(let snippet):
                seen.insert(snippet.id)
                snippets.append(snippet)
            case .failure(let error):
                let reason = (error as? SnippetProblem)?.rawValue
                    ?? "not a snippet: text is missing, or a value is of the wrong kind"
                unreadable.append(UnreadableSnippet(position: position, reason: reason, json: slot.json))
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        var list = c.nestedUnkeyedContainer(forKey: .snippets)
        for snippet in snippets { try list.encode(snippet) }
        for entry in unreadable.sorted(by: { $0.position < $1.position }) {
            if let json = entry.json { try list.encode(json) }
        }
    }
}
