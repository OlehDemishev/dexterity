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

    /// Whether `text` can be a variable's name or value: 1 to 40 characters of letters (any script, with their marks), digits, single
    /// spaces between others, and `- _ . : / +`. No quotation marks, no control, format or line-break characters, no blank at either
    /// end: a name is shown inside quotation marks in the approval list and the sentence, so nothing in it may end the quotation
    /// or hide (ADR-0053). Anything else is unreadable from a file and never saved.
    public static func isValid(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= maxLength else { return false }
        var previousWasSpace = true  // so a space at the start fails
        for scalar in text.unicodeScalars {
            if scalar == " " {
                if previousWasSpace { return false }
                previousWasSpace = true
                continue
            }
            previousWasSpace = false
            if allowedPunctuation.contains(scalar) { continue }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .decimalNumber:
                continue
            default:
                return false
            }
        }
        return !previousWasSpace  // and none at the end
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

    public init() {}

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
        return values.apply(actions)
    }

    /// Everything `off`. True if something was on.
    @discardableResult
    public func clear() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return values.clear()
    }

    /// Forgets the variables not in `names` (a reload). True if something went.
    @discardableResult
    public func keep(only names: Set<String>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return values.keep(only: names)
    }
}
