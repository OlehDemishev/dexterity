import Foundation

/// Immutable lookup table "trigger → rules", rebuilt on every config change and swapped atomically (ADR-0006).
/// The input thread asks it whether to swallow a key press, so `match` must stay O(1) and allocation-free
/// in the common case.
public final class RuleIndex: @unchecked Sendable {
    public let rules: [Rule]
    public let excludedApps: Set<String>
    private let byTrigger: [Trigger: [Rule]]

    /// Triggers that have at least one enabled rule. Modules use this to arm only what is needed (ADR-0005).
    public let activeTriggers: Set<Trigger>

    public init(rules: [Rule], excludedApps: [String]) {
        self.rules = rules
        self.excludedApps = Set(excludedApps)
        var map: [Trigger: [Rule]] = [:]
        for rule in rules where rule.enabled {
            map[rule.trigger, default: []].append(rule)
        }
        // App-specific rules win over global ones with the same trigger.
        for (trigger, list) in map {
            map[trigger] = list.filter(\.isAppSpecific) + list.filter { !$0.isAppSpecific }
        }
        byTrigger = map
        activeTriggers = Set(map.keys)
    }

    public static let empty = RuleIndex(rules: [], excludedApps: [])

    public func match(_ trigger: Trigger, frontBundleID: String?) -> Rule? {
        if let frontBundleID, excludedApps.contains(frontBundleID) { return nil }
        guard let candidates = byTrigger[trigger] else { return nil }
        return candidates.first { $0.applies(toBundleID: frontBundleID) }
    }

    public func activeTriggers(forModule moduleID: String) -> Set<Trigger> {
        activeTriggers.filter { $0.sourceModuleID == moduleID }
    }

    public func rule(named name: String) -> Rule? {
        rules.first { $0.name == name }
    }
}
