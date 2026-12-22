import Foundation

/// One rule: "When <trigger> in <apps> do <actions>" (ADR-0017).
public struct Rule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var trigger: Trigger
    /// Bundle IDs where the rule works. nil or empty = everywhere.
    public var onlyInApps: [String]?
    /// Bundle IDs where the rule never works.
    public var exceptApps: [String]?
    public var actions: [Action]
    /// The URL scheme may run this rule (`dexterity://run?name=…`). Off by default (ADR-0016).
    public var allowExternalRun: Bool
    /// A click rule (#56, ADR-0040): the normal click does not happen, the rule runs instead. Missing in a
    /// file, or false: the normal click happens as well. Means nothing for other triggers. Where a click
    /// cannot be kept back (one finger outside the corners, Dexterity's own windows, …) the rule runs as if
    /// this were false: `suppressesNormalClick`.
    public var suppressClick: Bool
    /// All of these must hold for the rule to exist for an event (#108, ADR-0053). Written inside the trigger, as
    /// `{"conditional": {"trigger": …, "conditions": […]}}`, a trigger older versions cannot read: they skip the rule and keep it
    /// (ADR-0030) instead of running it without its conditions. A rule with none is written exactly as before.
    public var conditions: [RuleCondition]

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        trigger: Trigger,
        onlyInApps: [String]? = nil,
        exceptApps: [String]? = nil,
        actions: [Action],
        allowExternalRun: Bool = false,
        suppressClick: Bool = false,
        conditions: [RuleCondition] = []
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.onlyInApps = onlyInApps
        self.exceptApps = exceptApps
        self.actions = actions
        self.allowExternalRun = allowExternalRun
        self.suppressClick = suppressClick
        self.conditions = conditions
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, trigger, onlyInApps, exceptApps, actions, allowExternalRun, suppressClick
    }

    /// Lenient decoding for hand-written and AI-written JSON: id, name, enabled may be omitted.
    public init(from decoder: Decoder) throws {
        try self.init(decoding: decoder, raw: try? RawJSON(from: decoder))
    }

    /// `raw` is the rule's JSON as plain values, read once by whoever has it already (`UnreadableRule.Slot` reads it to keep the rule).
    /// nil means it could not be built (a number no Swift type holds): the check for conditions in a wrong place cannot be made then,
    /// so the rule is unreadable, never read without the check.
    init(decoding decoder: Decoder, raw: RawJSON?) throws {
        guard let raw else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: Self.cannotBeChecked))
        }
        if Self.hasMisplacedConditionKey(raw) {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: Self.conditionsBesideTheTrigger))
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        // A leader sequence written without `modifiers` (plain F13) or without `keys` is read, with none (#107): hand-written files.
        // Any other trigger decodes exactly as before, so no existing file or fingerprint changes. The same inside `conditional`
        // (`ConditionalTrigger`), which is the one place the conditions are.
        let wrapped: ConditionalTrigger
        do {
            wrapped = try c.decode(ConditionalTrigger.self, forKey: .trigger)
        } catch {
            guard LenientKeySequence.isExactlyOne(in: c, forKey: .trigger), let lenient = try? c.decode(LenientKeySequence.self, forKey: .trigger) else { throw error }
            wrapped = ConditionalTrigger(trigger: lenient.trigger, conditions: [])
        }
        trigger = wrapped.trigger.canonical
        conditions = wrapped.conditions
        onlyInApps = try c.decodeIfPresent([String].self, forKey: .onlyInApps)
        exceptApps = try c.decodeIfPresent([String].self, forKey: .exceptApps)
        actions = try c.decode([Action].self, forKey: .actions)
        allowExternalRun = try c.decodeIfPresent(Bool.self, forKey: .allowExternalRun) ?? false
        // Added after schema version 1 as an optional key (#56): missing means the normal click happens.
        suppressClick = try c.decodeIfPresent(Bool.self, forKey: .suppressClick) ?? false
    }

    /// As before #56, plus `suppressClick` only where it is true: files of rules that never keep back a click
    /// are written exactly as before.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(ConditionalTrigger(trigger: trigger, conditions: conditions), forKey: .trigger)
        try c.encodeIfPresent(onlyInApps, forKey: .onlyInApps)
        try c.encodeIfPresent(exceptApps, forKey: .exceptApps)
        try c.encode(actions, forKey: .actions)
        try c.encode(allowExternalRun, forKey: .allowExternalRun)
        if suppressClick { try c.encode(true, forKey: .suppressClick) }
    }

    /// The fixed description of the error above: `UnreadableRule` tells it from every other one by this text.
    static let conditionsBesideTheTrigger = "conditions beside the trigger"
    static let cannotBeChecked = "the rule cannot be checked"

    /// One walk over the raw JSON of a rule: a key that is `condition`, `conditions` or `conditional` without regard to case is allowed
    /// in exactly two places, spelled exactly so: `conditional` in `trigger` and `conditions` in `trigger.conditional`. Only keys count,
    /// never values (a shell command may hold the word).
    static func hasMisplacedConditionKey(_ raw: RawJSON) -> Bool {
        let words: Set<String> = ["condition", "conditions", "conditional"]
        func walk(_ node: RawJSON, _ path: [String]) -> Bool {
            switch node {
            case .object(let object):
                for (key, value) in object {
                    if words.contains(key.lowercased()) {
                        let allowed = (path == ["trigger"] && key == "conditional") || (path == ["trigger", "conditional"] && key == "conditions")
                        if !allowed { return true }
                    }
                    if walk(value, path + [key]) { return true }
                }
                return false
            case .array(let items):
                for item in items where walk(item, path + ["#"]) { return true }
                return false
            default:
                return false
            }
        }
        return walk(raw, [])
    }

    public var isAppSpecific: Bool {
        !(onlyInApps ?? []).isEmpty
    }

    public var executesCode: Bool {
        actions.contains(where: \.executesCode)
    }

    /// The rule keeps back the normal click (#56, ADR-0040): a click rule that asks for it, where it may. A
    /// one-finger click outside the four corners never does, whatever the file says (`ClickSuppression`).
    public var suppressesNormalClick: Bool {
        guard suppressClick, case .trackpadClick(let fingers, let zone) = trigger else { return false }
        return ClickSuppression.allows(fingers: fingers, zone: zone)
    }

    /// Whether the file can hold the rule and read it back as it is: every condition and variable action within the limits (ADR-0053).
    /// The engine refuses to save a rule that fails this, as it would be unreadable (and so off) at the next read.
    public var canBeStored: Bool {
        conditions.allSatisfy(\.isWellFormed) && actions.allSatisfy(\.canBeStored)
    }

    /// A continuous trigger with exactly one continuous action, or a discrete trigger with only discrete
    /// actions (ADR-0036). A rule that mixes them is refused by the editor and never runs.
    public var isWellFormed: Bool {
        // A drawn shape begins in a way a rule can use (ADR-0046), or never runs.
        guard trigger.hasUsableWay else { return false }
        if trigger.isContinuous {
            return actions.count == 1 && actions[0].isContinuous
        }
        return !actions.contains(where: \.isContinuous)
    }

    /// The rule exists for an event in `context`: its apps include the app in front and every condition holds (ADR-0053 point 4).
    /// No allocation.
    public func applies(in context: RuleContext) -> Bool {
        guard appliesToApp(context.frontBundleID) else { return false }
        for condition in conditions where !condition.holds(in: context.variables) { return false }
        return true
    }

    /// Only the app part of `applies(in:)`: the editor and `runRule` by name, which ignore the variables where they ignore the apps.
    public func appliesToApp(_ bundleID: String?) -> Bool {
        if let only = onlyInApps, !only.isEmpty {
            guard let bundleID, only.contains(bundleID) else { return false }
        }
        if let except = exceptApps, let bundleID, except.contains(bundleID) {
            return false
        }
        return true
    }

    /// The sentence shown in the rule editor.
    /// With bundle IDs for apps, in the app's language (#41). `Command.summary` asks for it in English.
    public var sentence: String {
        RuleSentence(RuleDraft(rule: self)).text
    }
}


struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// A rule's trigger as the file has it: the trigger itself, or `{"conditional": {"trigger": …, "conditions": […]}}` (#108, ADR-0053).
/// Older versions know no `conditional` trigger, so they cannot read such a rule and keep it unchanged instead of running it
/// without its conditions. The inner trigger is never `conditional` again, the list is never empty, and a condition this version
/// cannot read makes the whole rule unreadable.
struct ConditionalTrigger: Codable {
    var trigger: Trigger
    var conditions: [RuleCondition]

    private enum Outer: String, CodingKey { case conditional }
    private enum Inner: String, CodingKey { case trigger, conditions }

    /// Every key of an object, known or not: `allKeys` of a container with a closed set of keys lists only the known ones.
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(trigger: Trigger, conditions: [RuleCondition]) {
        self.trigger = trigger
        self.conditions = conditions
    }

    init(from decoder: Decoder) throws {
        let outer = try decoder.container(keyedBy: Outer.self)
        guard outer.contains(.conditional) else {
            trigger = try Trigger(from: decoder)
            conditions = []
            return
        }
        // Nothing but the one key: a `conditional` beside another trigger is a file this version does not understand.
        guard try decoder.container(keyedBy: AnyKey.self).allKeys.count == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .conditional, in: outer, debugDescription: "A conditional trigger has no other keys")
        }
        // Nothing but a trigger and its conditions inside either: a key this version does not know could limit the rule further.
        let known: Set<String> = ["trigger", "conditions"]
        guard try outer.nestedContainer(keyedBy: AnyKey.self, forKey: .conditional).allKeys.allSatisfy({ known.contains($0.stringValue) }) else {
            throw DecodingError.dataCorruptedError(forKey: .conditional, in: outer, debugDescription: "Unknown key in a conditional trigger")
        }
        let inner = try outer.nestedContainer(keyedBy: Inner.self, forKey: .conditional)
        // `Trigger` reads one key; a nested `conditional` is not one of its cases, so it fails there. A leader sequence without
        // `modifiers` or `keys` is read here too (#107), as it is outside `conditional`.
        do {
            trigger = try inner.decode(Trigger.self, forKey: .trigger)
        } catch {
            guard LenientKeySequence.isExactlyOne(in: inner, forKey: .trigger), let lenient = try? inner.decode(LenientKeySequence.self, forKey: .trigger) else { throw error }
            trigger = lenient.trigger
        }
        conditions = try inner.decode([RuleCondition].self, forKey: .conditions)
        guard !conditions.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .conditions, in: inner, debugDescription: "A conditional trigger has at least one condition")
        }
    }

    func encode(to encoder: Encoder) throws {
        guard !conditions.isEmpty else {
            try trigger.encode(to: encoder)
            return
        }
        var outer = encoder.container(keyedBy: Outer.self)
        var inner = outer.nestedContainer(keyedBy: Inner.self, forKey: .conditional)
        try inner.encode(trigger, forKey: .trigger)
        try inner.encode(conditions, forKey: .conditions)
    }
}
