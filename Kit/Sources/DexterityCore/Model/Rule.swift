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

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        trigger: Trigger,
        onlyInApps: [String]? = nil,
        exceptApps: [String]? = nil,
        actions: [Action],
        allowExternalRun: Bool = false
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.onlyInApps = onlyInApps
        self.exceptApps = exceptApps
        self.actions = actions
        self.allowExternalRun = allowExternalRun
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, trigger, onlyInApps, exceptApps, actions, allowExternalRun
    }

    /// Lenient decoding for hand-written and AI-written JSON: id, name, enabled may be omitted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        trigger = try c.decode(Trigger.self, forKey: .trigger)
        onlyInApps = try c.decodeIfPresent([String].self, forKey: .onlyInApps)
        exceptApps = try c.decodeIfPresent([String].self, forKey: .exceptApps)
        actions = try c.decode([Action].self, forKey: .actions)
        allowExternalRun = try c.decodeIfPresent(Bool.self, forKey: .allowExternalRun) ?? false
    }

    public var isAppSpecific: Bool {
        !(onlyInApps ?? []).isEmpty
    }

    public var executesCode: Bool {
        actions.contains(where: \.executesCode)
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
    public var sentence: String {
        var scope = "any app"
        if let only = onlyInApps, !only.isEmpty { scope = only.joined(separator: ", ") }
        if let except = exceptApps, !except.isEmpty { scope += " except " + except.joined(separator: ", ") }
        let doing = actions.map(\.title).joined(separator: ", then ")
        return "When \(trigger.title) in \(scope), do \(doing)"
    }
}
