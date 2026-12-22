import Foundation

/// Which gestures the rules can run now (#132, ADR-0053 point 4): the index and one snapshot of the app in front and the
/// variables, taken when a touch begins. The arbiter uses the recognizers of exactly these triggers for that touch, so a
/// rule that does not apply now takes no touch from another one: the touch is decided as if that rule did not exist.
/// Never used to run anything: the engine checks again, from its own snapshot, when a gesture fires. A value of two
/// references and a flag: making one allocates nothing.
public struct TouchRules: Sendable {
    public let index: RuleIndex
    public let context: RuleContext
    /// Dexterity is paused: what the visualizer says instead of the conditions (Pause turns every variable off).
    public let paused: Bool

    public init(index: RuleIndex, context: RuleContext, paused: Bool = false) {
        self.index = index
        self.context = context
        self.paused = paused
    }

    /// Some rule for exactly this trigger applies. Not the zone chain: a corner tap whose rule does not apply is armed
    /// no more precisely than the rules that do apply ask for.
    public func applies(_ trigger: Trigger) -> Bool {
        index.applies(exactly: trigger, in: context)
    }

    /// Why a gesture that rules use runs none of them now, for the touch visualizer; nil when no rule uses it (also not
    /// in a less specific zone) or one applies.
    public func whyNot(_ trigger: Trigger) -> FireOutcome? {
        guard index.hasRules(for: trigger), index.match(trigger, in: context) == nil else { return nil }
        return paused ? .paused : index.unmatched(trigger, in: context)
    }
}
