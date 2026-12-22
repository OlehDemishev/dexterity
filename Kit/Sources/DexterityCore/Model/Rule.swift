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

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        trigger: Trigger,
        onlyInApps: [String]? = nil,
        exceptApps: [String]? = nil,
        actions: [Action],
        allowExternalRun: Bool = false,
        suppressClick: Bool = false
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
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, trigger, onlyInApps, exceptApps, actions, allowExternalRun, suppressClick
    }

    /// Lenient decoding for hand-written and AI-written JSON: id, name, enabled may be omitted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        // A leader sequence written without `modifiers` (plain F13) or without `keys` is read, with none (#107): hand-written files.
        // Any other trigger decodes exactly as before, so no existing file or fingerprint changes.
        let decoded: Trigger
        do {
            decoded = try c.decode(Trigger.self, forKey: .trigger)
        } catch {
            guard LenientKeySequence.isExactlyOne(in: c, forKey: .trigger), let lenient = try? c.decode(LenientKeySequence.self, forKey: .trigger) else { throw error }
            decoded = lenient.trigger
        }
        trigger = decoded.canonical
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
        try c.encode(trigger, forKey: .trigger)
        try c.encodeIfPresent(onlyInApps, forKey: .onlyInApps)
        try c.encodeIfPresent(exceptApps, forKey: .exceptApps)
        try c.encode(actions, forKey: .actions)
        try c.encode(allowExternalRun, forKey: .allowExternalRun)
        if suppressClick { try c.encode(true, forKey: .suppressClick) }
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

    public func applies(toBundleID bundleID: String?) -> Bool {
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
