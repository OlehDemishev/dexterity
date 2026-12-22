import Foundation
import os

/// A number that grows whenever the app in front or a variable changes (#132). Whoever changes one of them writes the
/// value first and counts second, so a reader that sees the new number sees the new value. One short lock to read.
public final class ContextChanges: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    public init() {}

    public var value: Int { count.withLock { $0 } }

    public func note() { count.withLock { $0 += 1 } }
}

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

    /// The counter of the context, and its number read before `context` was: a later number means the context may have
    /// changed, and an undecided touch asks again (GestureArbiter rule 16). nil: never asked again.
    public let changes: ContextChanges?
    public let generation: Int

    public init(index: RuleIndex, context: RuleContext, paused: Bool = false, changes: ContextChanges? = nil,
                generation: Int = 0) {
        self.index = index
        self.context = context
        self.paused = paused
        self.changes = changes
        self.generation = generation
    }

    /// The context has changed since these rules were read.
    var isOutdated: Bool {
        guard let changes else { return false }
        return changes.value != generation
    }

    /// Some click or Force Click rule applies: without one no mouse tap would be there to tell of a click.
    var clickRulesApply: Bool {
        index.activeTriggers.contains { $0.isClick && applies($0) }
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
