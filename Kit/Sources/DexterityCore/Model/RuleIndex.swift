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
    /// The fingerprint of every enabled rule that needs an approval, by id (ADR-0034). Worked out here, on
    /// the thread that builds the index (main), so the input thread never encodes or hashes a rule.
    private let fingerprints: [UUID: RuleFingerprint]

    public init(rules: [Rule], excludedApps: [String]) {
        self.rules = rules
        self.excludedApps = Set(excludedApps)
        var map: [Trigger: [Rule]] = [:]
        // A rule that mixes continuous and discrete parts never runs (ADR-0036): left out, so it arms nothing.
        for rule in rules where rule.enabled && rule.isWellFormed {
            map[rule.trigger.canonical, default: []].append(rule)
        }
        // App-specific rules win over global ones with the same trigger.
        for (trigger, list) in map {
            map[trigger] = list.filter(\.isAppSpecific) + list.filter { !$0.isAppSpecific }
        }
        byTrigger = map
        activeTriggers = Set(map.keys)
        var prints: [UUID: RuleFingerprint] = [:]
        for rule in rules where rule.enabled && rule.needsApproval {
            prints[rule.id] = rule.fingerprint
        }
        fingerprints = prints
    }

    /// The fingerprint worked out when the index was built, for a rule of this index that needs an
    /// approval; nil otherwise. A lookup, no hashing.
    public func fingerprint(of rule: Rule) -> RuleFingerprint? {
        fingerprints[rule.id]
    }

    public static let empty = RuleIndex(rules: [], excludedApps: [])

    /// The rule to run for `trigger` in the front app, or nil.
    ///
    /// A zoned tap or double tap is tried from the most specific zone to the least (`Trigger.matchChain`,
    /// ADR-0039): a corner, its two edges, its quarter, its part, then the whole trackpad. Each step applies
    /// the app filters, so if no corner rule applies in the front app the next zone is tried, and so on. At
    /// most one rule is returned. No allocation: the chain is stored once per zone (`TapZone.lessSpecificZones`).
    public func match(_ trigger: Trigger, frontBundleID: String?) -> Rule? {
        if let frontBundleID, excludedApps.contains(frontBundleID) { return nil }
        if let rule = first(trigger, frontBundleID) { return rule }
        guard let zone = trigger.tapZone else { return nil }
        for fallback in zone.lessSpecificZones {
            if let rule = first(trigger.withTapZone(fallback), frontBundleID) { return rule }
        }
        return first(trigger.withTapZone(nil), frontBundleID)
    }

    private func first(_ trigger: Trigger, _ frontBundleID: String?) -> Rule? {
        byTrigger[trigger]?.first(where: { $0.applies(toBundleID: frontBundleID) })
    }

    /// Why `match` found no rule, for the touch visualizer (#54): the app in front is excluded, the rules
    /// for the trigger work only in other apps, or there is none. No allocation, like `match`.
    public func unmatched(_ trigger: Trigger, frontBundleID: String?) -> FireOutcome {
        if let frontBundleID, excludedApps.contains(frontBundleID) { return .appExcluded }
        if byTrigger[trigger]?.isEmpty == false { return .onlyInOtherApps }
        guard let zone = trigger.tapZone else { return .noRule }
        for fallback in zone.lessSpecificZones where byTrigger[trigger.withTapZone(fallback)]?.isEmpty == false {
            return .onlyInOtherApps
        }
        return byTrigger[trigger.withTapZone(nil)]?.isEmpty == false ? .onlyInOtherApps : .noRule
    }

    public func activeTriggers(forModule moduleID: String) -> Set<Trigger> {
        activeTriggers.filter { $0.sourceModuleID == moduleID }
    }

    public func rule(named name: String) -> Rule? {
        rules.first { $0.name == name }
    }
}
