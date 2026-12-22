import Foundation

/// What the engine did with a trigger the trackpad recognized (#54). Decided by the engine's own firing
/// code (`Engine.fire`, `Engine.beginContinuous`), on the input thread, with the same snapshots it fires
/// with; the touch visualizer only shows it. No allocation: a rule's name is a reference to its string.
public enum FireOutcome: Hashable, Sendable {
    /// The rule ran (a slide: it began to follow the finger).
    case ran(rule: String)
    /// A click's rule ran when the button went down, and the normal click was kept back (#56).
    case ranInsteadOfClick(rule: String)
    /// Dexterity is paused.
    case paused
    /// The app in front is in the list of apps Dexterity leaves alone (`excludedApps` in config.json).
    case appExcluded
    /// Rules exist for it, but each is limited to other apps than the one in front.
    case onlyInOtherApps
    /// Rules exist for it in the app in front, but their conditions do not hold now (#108, ADR-0053): a variable is not what they ask.
    case conditionsNotMet
    /// No rule is on for it, e.g. a tap in a zone no rule uses.
    case noRule
    /// The rule waits for an approval in the Rules window (ADR-0034).
    case waitsForApproval(rule: String)
    /// A trigger recording took it (the Rules window's Record button).
    case recordedAsTrigger
    /// A rule that follows the fingers applies, but no gesture could begin (another one is under way, or Dexterity
    /// quits).
    case slideNotStarted
    /// Not worked out: the touch visualizer was closed when it fired.
    case unexplained

    /// Whether a rule ran.
    public var ran: Bool {
        switch self {
        case .ran, .ranInsteadOfClick: return true
        default: return false
        }
    }
}

/// Why a gesture that only the visualizer's own check recognized has no rule armed for it (#54). Worked
/// out on the main thread from the rules file and the approvals: `explain`.
public enum UnarmedReason: Hashable, Sendable {
    /// No rule uses this gesture.
    case noRule
    /// A rule uses it, but it is off.
    case ruleOff(rule: String)
    /// A rule uses it, but it waits for an approval (ADR-0034).
    case waitsForApproval(rule: String)
    /// A rule is on for it, yet Dexterity did not take it this time (it was busy with another gesture, or
    /// the rules changed while the fingers were down).
    case notTaken(rule: String)

    /// The reason for `trigger`, from `rules` in file order. `allowed` is the approval gate (ADR-0034). A
    /// zoned tap also looks at the rules of the zones that hold it and of the whole trackpad (`Trigger.matchChain`).
    public static func explain(_ trigger: Trigger, rules: [Rule], allowed: (Rule) -> Bool) -> UnarmedReason {
        let chain = trigger.matchChain
        let matching = rules.filter { chain.contains($0.trigger) }
        if let rule = matching.first(where: { $0.enabled && $0.isWellFormed && allowed($0) }) {
            return .notTaken(rule: rule.name)
        }
        if let rule = matching.first(where: { $0.enabled && !allowed($0) }) {
            return .waitsForApproval(rule: rule.name)
        }
        if let rule = matching.first(where: { !$0.enabled }) {
            return .ruleOff(rule: rule.name)
        }
        return .noRule
    }
}

/// What came of one touch session, for the touch visualizer (#54).
public enum TouchVerdict: Hashable, Sendable {
    /// The trackpad's own session recognized it, and the engine did `outcome` with it.
    case handled(Trigger, FireOutcome)
    /// Only the visualizer's check, with every gesture armed, recognized it: no rule armed it. The reason is
    /// nil until the engine has looked at the rules (main thread).
    case unarmed(Trigger, UnarmedReason?)
    /// Nothing was recognized: why, most relevant first (`TouchDiagnostics.relevantMisses`), for a touch
    /// with this many fingers at most.
    case nothing(fingers: Int, misses: [RecognizerMiss])
    /// A tap waited for a second one (a double-tap rule uses its place), none came, and no rule uses the
    /// tap alone, so nothing ran (#55).
    case noSecondTap(Trigger)
    /// A click whose rule fires at the up, but the fingers moved while pressing: a drag, so nothing ran (#56).
    case clickDragged(Trigger)
    /// The trackpad was clicked, but which fingers pressed could not be told (stale frames, two trackpads at
    /// once): the normal click happened and nothing ran (#56).
    case clickFingersUnknown

    /// The gesture, if one was recognized.
    public var trigger: Trigger? {
        switch self {
        case .handled(let trigger, _), .unarmed(let trigger, _), .noSecondTap(let trigger), .clickDragged(let trigger):
            return trigger
        case .nothing, .clickFingersUnknown: return nil
        }
    }

    /// A rule ran.
    public var ran: Bool {
        if case .handled(_, let outcome) = self { return outcome.ran }
        return false
    }

    /// One sentence: what was recognized and what came of it. Spoken by VoiceOver too.
    public var headline: String { headline(shapes: .readyMade) }

    /// The same, naming a shape of one's own by its name (ADR-0046).
    public func headline(shapes: ShapeLibrary) -> String {
        switch self {
        case .handled(let trigger, let outcome):
            return Self.headline(trigger.title(shapes: shapes), outcome)
        case .unarmed(let trigger, let reason):
            let gesture = trigger.title(shapes: shapes)
            switch reason ?? .noRule {
            case .noRule:
                return Self.headline(gesture, .noRule)
            case .ruleOff(let rule):
                return Loc.format("%1$@: recognized, but the rule “%2$@” is off.", gesture, rule, comment: "Touch Visualizer: the gesture (e.g. “4-finger tap”) has a rule, but the rule is switched off. %2$@ is the rule's name. Use the quotation marks of your language.")
            case .waitsForApproval(let rule):
                return Self.headline(gesture, .waitsForApproval(rule: rule))
            case .notTaken(let rule):
                return Loc.format("%1$@: recognized, but this time the rule “%2$@” did not run. Try once more.", gesture, rule, comment: "Touch Visualizer: the gesture was recognized by the visualizer's check, but Dexterity itself did not take it (busy with another gesture, or the rules changed meanwhile). %2$@ is the rule's name.")
            }
        case .clickDragged(let trigger):
            return Loc.format("%@: the fingers moved while the trackpad was pressed, so it was a drag and no rule ran.", trigger.title(shapes: shapes), comment: "Touch Visualizer: a click (e.g. “3-finger click”) has a rule, but the pointer moved while the trackpad was held down (selecting text, moving a window): a drag, not a click.")
        case .clickFingersUnknown:
            return Loc.string("The trackpad was clicked, but Dexterity could not tell which fingers pressed, so the normal click happened and no rule ran.", comment: "Touch Visualizer: a click whose fingers are not known (the trackpad's frames stopped for a moment, or two trackpads were pressed at once).")
        case .noSecondTap(let trigger):
            return Loc.format("%@: Dexterity waited for a second tap, but none came, and no rule uses this tap alone.", trigger.title(shapes: shapes), comment: "Touch Visualizer: a tap (e.g. “2-finger tap on the upper part”) waited for a second one because a double-tap rule uses it; no second tap came in time, and no rule uses the single tap, so nothing ran.")
        case .nothing(let fingers, let misses):
            if fingers == 1 {
                // Shown only for a finger near or in an edge strip, or one that was no tap for a reason other
                // than moving (#55); ordinary pointing gets no verdict.
                if misses.first?.kind == .tap(fingers: 1) {
                    return Loc.string("Nothing recognized: the finger did not make a tap.", comment: "Touch Visualizer: one finger touched, and a rule uses a 1-finger tap, but the touch was no tap. The reason follows on its own line.")
                }
                return Loc.string("Nothing recognized: the finger did not start an edge slide.", comment: "Touch Visualizer: one finger touched near the left or right edge, but no edge slide began. The reason follows on its own line.")
            }
            return Loc.format("Nothing recognized with %lld fingers.", fingers, comment: "Touch Visualizer: a touch with this many fingers that was no gesture Dexterity knows. Plural.")
        }
    }

    /// The reasons nothing was recognized, most relevant first. Empty for a gesture. The window shows each
    /// gesture's title on a line of its own and the reason under it, never joined into one sentence.
    public var misses: [RecognizerMiss] {
        guard case .nothing(_, let misses) = self else { return [] }
        return misses
    }

    /// Nothing recognized with two fingers: most likely scrolling. Shown, but the next verdict takes its place
    /// instead of pushing it into the history (`TouchVerdictHistory`).
    public var isPassing: Bool {
        if case .nothing(2, _) = self { return true }
        return false
    }

    private static func headline(_ gesture: String, _ outcome: FireOutcome) -> String {
        switch outcome {
        case .ran(let rule):
            return Loc.format("%1$@: the rule “%2$@” ran.", gesture, rule, comment: "Touch Visualizer: the gesture (e.g. “4-finger tap”) was recognized and its rule ran. %2$@ is the rule's name. Use the quotation marks of your language.")
        case .ranInsteadOfClick(let rule):
            return Loc.format("%1$@: the rule “%2$@” ran instead of the normal click.", gesture, rule, comment: "Touch Visualizer: a click of the trackpad (e.g. “3-finger click”) ran its rule, and the click itself was kept back. %2$@ is the rule's name. Use the quotation marks of your language.")
        case .paused:
            return Loc.format("%@: recognized, but Dexterity is paused, so no rule ran.", gesture, comment: "Touch Visualizer: the gesture was recognized while Pause is on.")
        case .appExcluded:
            return Loc.format("%@: recognized, but Dexterity leaves the app in front alone (it is in the excluded apps).", gesture, comment: "Touch Visualizer: the app in front is in the list of apps Dexterity ignores (excludedApps in config.json).")
        case .onlyInOtherApps:
            return Loc.format("%@: recognized, but its rules work only in other apps than the one in front.", gesture, comment: "Touch Visualizer: the gesture's rules are limited to other apps.")
        case .conditionsNotMet:
            return Loc.format("%@: recognized, but the conditions of its rules do not hold now.", gesture, comment: "Touch Visualizer: the gesture's rules in the app in front each ask that a variable is, or is not, a value (“while navigation is on”), and that is not so now.")
        case .noRule:
            return Loc.format("%@: recognized, but no rule uses it.", gesture, comment: "Touch Visualizer: the gesture was recognized, but there is no rule for it.")
        case .waitsForApproval(let rule):
            return Loc.format("%1$@: recognized, but the rule “%2$@” waits for your approval in the Rules window.", gesture, rule, comment: "Touch Visualizer: the gesture's rule was added or changed outside Dexterity and waits for approval. %2$@ is the rule's name.")
        case .recordedAsTrigger:
            return Loc.format("%@: recorded as the trigger of a rule.", gesture, comment: "Touch Visualizer: the Rules window was recording a trigger and took this gesture.")
        case .slideNotStarted:
            return Loc.format("%@: recognized, but another gesture that follows the fingers was under way.", gesture, comment: "Touch Visualizer: a gesture that follows the fingers (a slide along an edge, a slide with 3-5 fingers) was recognized, but another such gesture was still under way, so it did not begin.")
        case .unexplained:
            return Loc.format("%@: recognized.", gesture, comment: "Touch Visualizer: the gesture was recognized; what happened next is not known.")
        }
    }
}
