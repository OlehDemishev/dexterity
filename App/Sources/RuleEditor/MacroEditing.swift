import Foundation
import DexterityCore

/// What the user chose for the pauses of one macro, and what the steps were before: "Keep" puts them back, as long as
/// nothing else changed them.
struct MacroPauseBase {
    var original: [MacroStep]
    var applied: [MacroStep]
    var choice: MacroPauses
}

enum MacroStepKind: CaseIterable {
    case key, click, pause

    func makeStep() -> MacroStep {
        switch self {
        case .key: return .key(combo: KeyCombo(key: "", modifiers: []), app: nil)
        case .click: return .click(MacroClick())
        case .pause: return .pause(seconds: 1)
        }
    }
}

/// The steps of "Play macro" (#114, ADR-0061) as the Rules window changes them.
extension RuleEditorModel {
    func macro(ruleID: UUID, actionID: UUID) -> Macro? {
        session.draft(for: ruleID)?.actions.first { $0.id == actionID }?.action.macro
    }

    func editMacro(ruleID: UUID, actionID: UUID, _ change: (inout Macro) -> Void) {
        guard let old = macro(ruleID: ruleID, actionID: actionID) else { return }
        var new = old
        change(&new)
        guard new != old else { return }
        // A key being recorded belongs to the steps as they were: end it before they change.
        if new.steps != old.steps, case .macroKey(_, let recorded, _, _)? = recording, recorded == actionID {
            cancelRecording(silently: true)
        }
        // What the pauses were before a choice counts only until the steps are edited: no later state brings it back.
        if new.steps != old.steps { macroPauseBases[actionID] = nil }
        update(ruleID) { draft in draft.updateAction(id: actionID) { $0.withMacro(new) } }
    }

    /// The rule was saved, discarded or deleted: its steps from before a choice of the pauses are not kept.
    func forgetMacroPauses(of actions: [UUID]) {
        for id in actions where macroPauseBases[id] != nil { macroPauseBases[id] = nil }
    }

    func addMacroStep(ruleID: UUID, actionID: UUID, _ kind: MacroStepKind) {
        editMacro(ruleID: ruleID, actionID: actionID) { $0.append(kind.makeStep()) }
    }

    /// Changes the step at `index`, if it is still there.
    func editMacroStep(ruleID: UUID, actionID: UUID, at index: Int, _ change: (inout MacroStep) -> Void) {
        editMacro(ruleID: ruleID, actionID: actionID) { macro in
            guard macro.steps.indices.contains(index) else { return }
            change(&macro.steps[index])
        }
    }

    /// Which choice the picker shows: the one made here while the steps are still its result, else "Keep".
    func macroPauseChoice(ruleID: UUID, actionID: UUID) -> MacroPauses {
        guard let base = macroPauseBases[actionID], base.applied == macro(ruleID: ruleID, actionID: actionID)?.steps else { return .keep }
        return base.choice
    }

    /// False: the steps cannot take these pauses (too many steps, or too long together), and nothing changed.
    @discardableResult
    func setMacroPauses(ruleID: UUID, actionID: UUID, _ choice: MacroPauses) -> Bool {
        guard let steps = macro(ruleID: ruleID, actionID: actionID)?.steps else { return false }
        var original = steps
        if let base = macroPauseBases[actionID], base.applied == steps { original = base.original }
        guard let new = choice.apply(to: original), !new.isEmpty else { return false }
        editMacro(ruleID: ruleID, actionID: actionID) { $0.steps = new }
        macroPauseBases[actionID] = choice == .keep ? nil : MacroPauseBase(original: original, applied: new, choice: choice)
        return true
    }
}
