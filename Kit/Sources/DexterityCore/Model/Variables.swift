import Foundation

// Variables and conditions of rules (#108, ADR-0053). A variable has a name and a text value; one nobody has set is `off`. A rule
// may carry conditions ("while navigation is on"); a rule whose conditions do not hold does not exist for that event.

/// The limits of names and values, and the two values the editor offers.
public enum VariableRules {
    /// A name has 1 to 40 characters; a value 1 to 40.
    public static let maxLength = 40
    public static let off = "off"
    public static let on = "on"
    /// Press keys: at most this many key combinations in one action.
    public static let maxPressedKeys = 32

    /// The punctuation a name or value may hold besides letters, digits and single spaces.
    public static let allowedPunctuation: Set<Unicode.Scalar> = ["-", "_", ".", ":", "/", "+"]
    /// The apostrophes: only between two letters ("don't", "l’édition", "п’ять").
    public static let apostrophes: Set<Unicode.Scalar> = ["\u{0027}", "\u{2019}", "\u{02BC}"]
    /// At most this many scalars, besides `maxLength` characters (a letter may carry marks).
    public static let maxScalars = 120
    /// At most this many marks on one letter.
    public static let maxMarksPerLetter = 2

    /// The name or value as it is compared and written: in Unicode normalization form C, so the same word typed in two ways is
    /// the same variable. (Swift compares and hashes strings by canonical equivalence already; this is for what is written as bytes.)
    public static func canonical(_ text: String) -> String { text.precomposedStringWithCanonicalMapping }

    /// What is wrong with a name or value, or nil.
    public enum Problem: Equatable, Sendable {
        case empty
        /// More than 40 characters or more than 120 scalars.
        case tooLong
        /// This character may not be here: not allowed at all, or a mark or apostrophe or space in a place it may not be.
        case character(Unicode.Scalar)
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter: return true
        default: return false
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        let category = scalar.properties.generalCategory
        return category == .nonspacingMark || category == .spacingMark
    }

    /// The rule for names and values (ADR-0053 point 2), on the form C of the text:
    /// - letters (Lu, Ll, Lt, Lo) and decimal digits (Nd);
    /// - marks (Mn, Mc) only directly after a letter or its marks, at most 2 on a letter;
    /// - single spaces between other characters; `- _ . : / +`;
    /// - the apostrophes ' U+2019 U+02BC, only between two letters;
    /// - nothing `VisibleText` calls hidden; 1 to 40 characters and at most 120 scalars.
    /// A name is shown inside quotation marks in the approval list and the sentence, so nothing in it may end the quotation, look like
    /// one, or hide. Anything else is unreadable from a file and never saved.
    public static func problem(_ text: String) -> Problem? {
        let scalars = Array(canonical(text).unicodeScalars)
        if scalars.isEmpty { return .empty }
        if scalars.count > maxScalars || canonical(text).count > maxLength { return .tooLong }
        var marksOnLetter = 0
        for (index, scalar) in scalars.enumerated() {
            if VisibleText.kind(of: scalar) == .hidden && scalar != " " { return .character(scalar) }
            let before: Unicode.Scalar? = index > 0 ? scalars[index - 1] : nil
            let after: Unicode.Scalar? = index + 1 < scalars.count ? scalars[index + 1] : nil
            if scalar == " " {
                guard let before, let after, before != " ", after != " " else { return .character(scalar) }
                marksOnLetter = 0
                continue
            }
            // U+A78B and U+A78C (Latin saltillo) are letters that look like an apostrophe: refused, not a way round the rule.
            if scalar.value == 0xA78B || scalar.value == 0xA78C { return .character(scalar) }
            if apostrophes.contains(scalar) {
                // Between two letters; the letter before may carry marks.
                var previousLetter = false
                if let before { previousLetter = isLetter(before) || isMark(before) }
                guard previousLetter, let after, isLetter(after) else { return .character(scalar) }
                marksOnLetter = 0
                continue
            }
            if isMark(scalar) {
                guard let before, isLetter(before) || isMark(before), marksOnLetter < maxMarksPerLetter else { return .character(scalar) }
                marksOnLetter += 1
                // The mark on its own letter must not be shown as a code point (a right-to-left mark under a Latin letter is).
                var base = index - 1
                while base > 0, isMark(scalars[base]) { base -= 1 }
                if VisibleText.make(String(scalars[base]) + String(scalar)).text.contains("⟨U+") { return .character(scalar) }
                continue
            }
            marksOnLetter = 0
            if allowedPunctuation.contains(scalar) { continue }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .decimalNumber: continue
            default: return .character(scalar)
            }
        }
        return nil
    }

    public static func isValid(_ text: String) -> Bool { problem(text) == nil }

    // MARK: Look-alikes

    /// Letters that are look-alikes of Latin ones by themselves: fullwidth and mathematical letters, IPA, phonetic extensions and the
    /// letterlike symbols. A name holding one is marked, whatever else it holds.
    private static func isLatinLookAlike(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xFF21...0xFF3A, 0xFF41...0xFF5A,  // fullwidth
             0x1D400...0x1D7FF,                 // mathematical alphanumerics
             0x0250...0x02AF,                   // IPA extensions
             0x1D00...0x1DBF,                   // phonetic extensions
             0x2100...0x214F,                   // letterlike symbols
             0x2C60...0x2C7F,                   // Latin extended-C
             0xAB30...0xAB6F:                   // Latin extended-E
            return true
        default:
            return false
        }
    }

    private static func isBasicLatin(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xAA, 0xBA, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F, 0x1E00...0x1EFF, 0xA720...0xA7FF: return true
        default: return false
        }
    }

    /// 1 Latin, 2 Greek, 3 Cyrillic, 4 any other script.
    private static func group(of scalar: Unicode.Scalar) -> Int {
        if isBasicLatin(scalar) { return 1 }
        switch scalar.value {
        case 0x370...0x3FF, 0x1F00...0x1FFF: return 2
        case 0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F: return 3
        default: return 4
        }
    }

    /// The name or value mixes alphabets, or holds a letter that is a look-alike of a Latin one by itself (#108): a Cyrillic "а" in a
    /// Latin word, an Armenian or Cherokee letter among Latin ones, a fullwidth "ａ", a mathematical "𝐚", the IPA "ɑ". Latin with
    /// any other script, or Greek with Cyrillic, counts; digits, marks and punctuation belong to no script; a name in one script is
    /// not marked.
    public static func mixesAlphabets(_ text: String) -> Bool {
        var seen = Set<Int>()
        for scalar in canonical(text).unicodeScalars where isLetter(scalar) {
            if isLatinLookAlike(scalar) { return true }
            seen.insert(group(of: scalar))
        }
        return seen.count > 1
    }

    private static let lookAlikes: [Unicode.Scalar: Unicode.Scalar] = {
        let pairs: [(String, String)] = [
            ("аеорсхуіјѕԁԍ", "aeopcxyijsdg"), ("АВЕКМНОРСТХУІЈЅ", "ABEKMHOPCTXYIJS"),
            ("οαεικνυρτχβγ", "oaeiknuptxbg"), ("ɑɡıӏ", "agil"), ("ΑΒΕΖΗΙΚΜΝΟΡΤΥΧ", "ABEZHIKMNOPTYX")
        ]
        var map: [Unicode.Scalar: Unicode.Scalar] = [:]
        for (from, to) in pairs {
            for (a, b) in zip(from.unicodeScalars, to.unicodeScalars) { map[a] = b }
        }
        return map
    }()

    /// The name with the letters that look like Latin ones turned into them, lower case: two names with the same skeleton look alike.
    public static func skeleton(_ text: String) -> String {
        // Compatibility forms (fullwidth, mathematical) become the plain letter; the three apostrophes are one. Look-alikes are
        // replaced before lower case is taken (a capital Н looks like H, its small н does not) and again after it.
        var plain = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
            plain.append(apostrophes.contains(scalar) ? "'" : lookAlikes[scalar] ?? scalar)
        }
        var out = String.UnicodeScalarView()
        for scalar in String(plain).lowercased().unicodeScalars { out.append(lookAlikes[scalar] ?? scalar) }
        return String(out)
    }
}

/// One thing a rule asks about a variable: it is, or is not, a value (ADR-0053 point 4).
public struct RuleCondition: Hashable, Sendable {
    public var variable: String
    public var isNegated: Bool
    public var value: String

    public init(variable: String, isNegated: Bool = false, value: String = VariableRules.on) {
        self.variable = variable
        self.isNegated = isNegated
        self.value = value
    }

    /// Whether the condition holds for these values. No allocation.
    public func holds(in values: VariableValues) -> Bool {
        (values.value(of: variable) == value) != isNegated
    }

    /// In the rule sentence and the list of a waiting rule: “navigation” is “on”. In the app's language.
    public var phrase: String {
        isNegated
            ? Loc.format("“%1$@” is not “%2$@”", variable, value, comment: "A condition of a rule: a variable (a switch that rules set and test) is not this value, e.g. “navigation” is not “on”. %1$@ is the variable's name, %2$@ the value. Use the quotation marks of your language. Reads after “while” in the rule sentence.")
            : Loc.format("“%1$@” is “%2$@”", variable, value, comment: "A condition of a rule: a variable (a switch that rules set and test) is this value, e.g. “navigation” is “on”. %1$@ is the variable's name, %2$@ the value. Use the quotation marks of your language. Reads after “while” in the rule sentence.")
    }

    /// All the conditions of a rule in one phrase: “a” is “on” and “b” is not “on”.
    public static func phrase(of conditions: [RuleCondition]) -> String {
        guard let first = conditions.first else { return "" }
        return conditions.dropFirst().reduce(first.phrase) { result, condition in
            Loc.format("%1$@ and %2$@", result, condition.phrase, comment: "Joins the conditions of a rule: “navigation” is “on” and “mode” is not “off”.")
        }
    }

    /// Both `variable` and `value` can be saved (1 to 40 characters).
    public var isWellFormed: Bool {
        VariableRules.isValid(variable) && VariableRules.isValid(value)
    }
}

/// `{"variable": "navigation", "is": "on"}` or `{"variable": "navigation", "isNot": "on"}`. Anything else (an unknown key, both
/// tests, neither, a name or value over 40 characters) is a decoding error: the rule is unreadable, never unconditional.
extension RuleCondition: Codable {
    private enum Keys: String, CodingKey { case variable, `is`, isNot }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: AnyKey.self)
        let known = Set(["variable", "is", "isNot"])
        guard all.allKeys.allSatisfy({ known.contains($0.stringValue) }) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: "Unknown key in a condition"))
        }
        let c = try decoder.container(keyedBy: Keys.self)
        let name = try c.decode(String.self, forKey: .variable)
        let positive = try c.decodeIfPresent(String.self, forKey: .is)
        let negative = try c.decodeIfPresent(String.self, forKey: .isNot)
        switch (positive, negative) {
        case (let value?, nil): self.init(variable: name, isNegated: false, value: value)
        case (nil, let value?): self.init(variable: name, isNegated: true, value: value)
        default:
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: "A condition needs exactly one of is and isNot"))
        }
        guard isWellFormed else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: "A variable name or value is empty or too long"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(variable, forKey: .variable)
        try c.encode(value, forKey: isNegated ? .isNot : .is)
    }
}

/// The values of all variables at one moment. Only variables that are not `off` are kept, so "all off" is empty and a snapshot of it
/// costs nothing.
public struct VariableValues: Hashable, Sendable {
    private var values: [String: String] = [:]

    public init() {}

    public init(_ pairs: [String: String]) {
        for (name, value) in pairs { set(name, to: value) }
    }

    public var isEmpty: Bool { values.isEmpty }

    /// The value of `name`: `off` for one nobody has set.
    public func value(of name: String) -> String {
        values[name] ?? VariableRules.off
    }

    /// Variables that are not `off`, sorted by name.
    public var active: [(name: String, value: String)] {
        values.sorted { $0.key < $1.key }.map { (name: $0.key, value: $0.value) }
    }

    public mutating func set(_ name: String, to value: String) {
        if value == VariableRules.off { values[name] = nil } else { values[name] = value }
    }

    /// `off` becomes `on`, anything else becomes `off`.
    public mutating func toggle(_ name: String) {
        set(name, to: value(of: name) == VariableRules.off ? VariableRules.on : VariableRules.off)
    }

    /// Does what the variable actions of `actions` say, in order; other actions change nothing. True if a value changed.
    @discardableResult
    public mutating func apply(_ actions: [Action]) -> Bool {
        let before = values
        for action in actions {
            switch action {
            case .setVariable(let name, let value): set(name, to: value)
            case .toggleVariable(let name): toggle(name)
            default: break
            }
        }
        return values != before
    }

    /// Everything off. True if something was on.
    @discardableResult
    public mutating func clear() -> Bool {
        defer { values = [:] }
        return !values.isEmpty
    }

    /// Keeps only the variables in `names` (a reload forgets a variable no rule mentions any more). True if something went.
    @discardableResult
    public mutating func keep(only names: Set<String>) -> Bool {
        let before = values.count
        values = values.filter { names.contains($0.key) }
        return values.count != before
    }
}

/// What decides whether a rule exists for an event: the app in front and the variables, read once from one snapshot
/// (ADR-0053 point 4). Every lookup of a rule takes one, so none can look at the app alone.
public struct RuleContext: Hashable, Sendable {
    public var frontBundleID: String?
    public var variables: VariableValues

    public init(frontBundleID: String?, variables: VariableValues = VariableValues()) {
        self.frontBundleID = frontBundleID
        self.variables = variables
    }

    /// The app in front, every variable off.
    public static func front(_ bundleID: String?) -> RuleContext {
        RuleContext(frontBundleID: bundleID)
    }
}

/// Variables that the rules mention (conditions, set and toggle actions), for the editor and for a reload.
public enum VariableNames {
    /// Every variable name some rule (enabled or not) tests or changes.
    public static func mentioned(in rules: [Rule]) -> Set<String> {
        var names = Set<String>()
        for rule in rules {
            for condition in rule.conditions { names.insert(condition.variable) }
            for action in rule.actions {
                switch action {
                case .setVariable(let name, _), .toggleVariable(let name): names.insert(name)
                default: break
                }
            }
        }
        return names
    }
}

extension VariableNames {
    /// The names the editor offers when a condition or an action asks for a variable: those other rules already use, sorted.
    public static func offered(in rules: [Rule]) -> [String] {
        mentioned(in: rules).sorted()
    }
}

/// Whether two lists of conditions can be true at the same time (the editor's "same trigger" warning). Two conditions on one variable
/// exclude each other when they want different values, or when one wants a value the other forbids. A negative condition
/// forbids one value only, so two negative ones never clash and a negative one beside a positive one clashes only on that value.
public enum ConditionCompatibility {
    public static func canHoldTogether(_ a: [RuleCondition], _ b: [RuleCondition]) -> Bool {
        possible(a + b)
    }

    /// False if some variable could never satisfy all of them.
    public static func possible(_ conditions: [RuleCondition]) -> Bool {
        var wanted: [String: String] = [:]
        for condition in conditions where !condition.isNegated {
            if let other = wanted[condition.variable], other != condition.value { return false }
            wanted[condition.variable] = condition.value
        }
        for condition in conditions where condition.isNegated {
            if wanted[condition.variable] == condition.value { return false }
        }
        return true
    }
}

/// The variables of a running Dexterity, in memory only (ADR-0053 point 8). The input thread reads and writes them, and so does main:
/// each operation takes the lock for a few dictionary steps and nothing else, and a rule's variable actions are applied together
/// under one hold, so two threads never lose a toggle.
public final class VariableStore: @unchecked Sendable {
    private let lock = NSLock()
    private var values = VariableValues()
    /// Counts every change of a value, after it was made (#132).
    private let changes: ContextChanges?

    public init(changes: ContextChanges? = nil) {
        self.changes = changes
    }

    /// All the values now: one value, a copy (a dictionary that is empty costs nothing).
    public func snapshot() -> VariableValues {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

    /// Applies the variable actions of a rule, in order, as one step. True if a value changed. `allowed` is asked under the same lock
    /// hold: a rule decided just before a Pause cannot set a variable after the Pause turned them all off, because the Pause sets
    /// its flag first and clears second.
    @discardableResult
    public func apply(_ actions: [Action], while allowed: () -> Bool = { true }) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard allowed() else { return false }
        return noted(values.apply(actions))
    }

    /// Everything `off`. True if something was on.
    @discardableResult
    public func clear() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return noted(values.clear())
    }

    /// Forgets the variables not in `names` (a reload). True if something went.
    @discardableResult
    public func keep(only names: Set<String>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return noted(values.keep(only: names))
    }

    private func noted(_ changed: Bool) -> Bool {
        if changed { changes?.note() }
        return changed
    }
}
