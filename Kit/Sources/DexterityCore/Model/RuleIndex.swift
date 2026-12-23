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
    /// Some armed gesture has a rule with conditions or an app filter, so which gestures can run depends on the context
    /// (#132). False: a touch leaves every armed gesture armed and reads nothing.
    public let limitsGestures: Bool

    public init(rules: [Rule], excludedApps: [String]) {
        self.rules = rules
        self.excludedApps = Set(excludedApps)
        var map: [Trigger: [Rule]] = [:]
        // A rule that mixes continuous and discrete parts never runs (ADR-0036): left out, so it arms nothing.
        for rule in rules where rule.enabled && rule.isWellFormed {
            map[rule.trigger.matchKey, default: []].append(rule)
        }
        // The order of precedence for one trigger (ADR-0053 point 5): rules for particular apps before rules for every app, in each
        // of those a rule with conditions before one without, then the order of the file. `Precedence.ordered` is that, once.
        for (trigger, list) in map {
            map[trigger] = Precedence.ordered(list)
        }
        byTrigger = map
        activeTriggers = Set(map.keys)
        limitsGestures = map.contains { trigger, list in
            trigger.sourceModuleID == "trackpad"
                && list.contains { !$0.conditions.isEmpty || $0.isAppSpecific || !($0.exceptApps ?? []).isEmpty }
        }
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

    /// The order in which the rules of one trigger are tried (ADR-0053 point 5). A stable sort by two flags, so the file's order
    /// breaks every tie. Public so a test can hold it against a brute-force oracle.
    public enum Precedence {
        public static func ordered(_ rules: [Rule]) -> [Rule] {
            var ordered: [Rule] = []
            // One pass per bucket, in the order of the ADR: particular apps with conditions, particular apps, every app with
            // conditions, every app. (Each pass is a plain loop: a chain of `+` over closures is slow for the older compiler.)
            for appSpecific in [true, false] {
                for conditional in [true, false] {
                    for rule in rules where rule.isAppSpecific == appSpecific && rule.conditions.isEmpty != conditional {
                        ordered.append(rule)
                    }
                }
            }
            return ordered
        }
    }

    /// The rule to run for `trigger` in `context` (the app in front and the variables, one snapshot), or nil. There is no way to
    /// ask without the context: a rule whose conditions do not hold does not exist for the event (ADR-0053 point 4).
    ///
    /// A zoned tap or double tap is tried from the most specific zone to the least (`Trigger.matchChain`,
    /// ADR-0039): a corner, its two edges, its quarter, its part, then the whole trackpad. Each step applies
    /// the app filters, so if no corner rule applies in the front app the next zone is tried, and so on. At
    /// most one rule is returned. No allocation: the chain is stored once per zone (`TapZone.lessSpecificZones`).
    public func match(_ trigger: Trigger, in context: RuleContext) -> Rule? {
        if let frontBundleID = context.frontBundleID, excludedApps.contains(frontBundleID) { return nil }
        if let rule = first(trigger, context) { return rule }
        guard let zone = trigger.tapZone else { return nil }
        for fallback in zone.lessSpecificZones {
            if let rule = first(trigger.withTapZone(fallback), context) { return rule }
        }
        return first(trigger.withTapZone(nil), context)
    }

    /// Some rule for exactly this trigger, no less specific zone, applies in `context` (#132). No allocation.
    public func applies(exactly trigger: Trigger, in context: RuleContext) -> Bool {
        if let frontBundleID = context.frontBundleID, excludedApps.contains(frontBundleID) { return false }
        return first(trigger, context) != nil
    }

    /// Some rule uses this trigger or, for a zoned tap, a less specific one, whether it applies now or not.
    public func hasRules(for trigger: Trigger) -> Bool {
        if byTrigger[trigger] != nil { return true }
        guard let zone = trigger.tapZone else { return false }
        return zone.lessSpecificZones.contains { byTrigger[trigger.withTapZone($0)] != nil }
            || byTrigger[trigger.withTapZone(nil)] != nil
    }

    private func first(_ trigger: Trigger, _ context: RuleContext) -> Rule? {
        byTrigger[trigger]?.first(where: { $0.applies(in: context) })
    }

    /// Why `match` found no rule, for the touch visualizer (#54): the app in front is excluded, the rules for the trigger work
    /// only in other apps, their conditions do not hold now, or there is none. No allocation, like `match`.
    public func unmatched(_ trigger: Trigger, in context: RuleContext) -> FireOutcome {
        if let frontBundleID = context.frontBundleID, excludedApps.contains(frontBundleID) { return .appExcluded }
        var exists = false
        var conditionsFail = false
        func look(_ trigger: Trigger) {
            guard let list = byTrigger[trigger] else { return }
            for rule in list {
                exists = true
                if rule.appliesToApp(context.frontBundleID) { conditionsFail = true }
            }
        }
        look(trigger)
        if let zone = trigger.tapZone {
            for fallback in zone.lessSpecificZones { look(trigger.withTapZone(fallback)) }
            look(trigger.withTapZone(nil))
        }
        if conditionsFail { return .conditionsNotMet }
        return exists ? .onlyInOtherApps : .noRule
    }

    public func activeTriggers(forModule moduleID: String) -> Set<Trigger> {
        activeTriggers.filter { $0.sourceModuleID == moduleID }
    }

    public func rule(named name: String) -> Rule? {
        rules.first { $0.name == name }
    }
}
