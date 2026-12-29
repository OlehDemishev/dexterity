import AppKit
import DexterityCore

/// The recording this editor started and waits for.
struct MacroRecordingTarget: Equatable {
    var number: Int
    var ruleID: UUID
    var actionID: UUID
    var origin: MacroOrigin
}

/// What was recorded, before the user takes it or not (#114, ADR-0061 part 2). In memory only: it holds what was typed.
struct MacroReview: Identifiable, Equatable {
    let id: Int
    let ruleID: UUID
    let actionID: UUID
    let origin: MacroOrigin
    /// The recorded steps with their own pauses, less the removed ones.
    var base: [MacroStep]
    var choice = MacroPauses.keep
    let leftOut: MacroLeftOut
    let end: MacroRecordingEnd
    /// Why "Use These Steps" did not work.
    var failure: String?

    /// What the list shows and what "Use These Steps" takes.
    var steps: [MacroStep] { choice.apply(to: base) ?? base }

    /// Removes the step the list shows at `index`.
    mutating func remove(at index: Int) {
        var shown = steps
        guard shown.indices.contains(index) else { return }
        failure = nil
        if shown[index].isPause {
            // What is shown becomes the steps; a pause taken out is not put back by a choice.
            shown.remove(at: index)
            base = shown
            choice = .keep
        } else {
            let ordinal = shown[..<index].filter { !$0.isPause }.count
            let places = base.indices.filter { !base[$0].isPause }
            if places.indices.contains(ordinal) { base.remove(at: places[ordinal]) }
        }
        // With nothing left to press or click, no pause is of use.
        if base.allSatisfy(\.isPause) { base = [] }
    }
}

/// "Record" of "Play macro" as the Rules and Keyboard sections use it.
extension RuleEditorModel {
    /// The button: what is still being typed in a field is taken over first, so it starts a moment later, and not at all if the
    /// window closed or another rule was chosen meanwhile.
    func requestMacroRecording(ruleID: UUID, actionID: UUID) {
        discardMacroRecording()
        let discards = macroDiscards
        DispatchQueue.main.async { [weak self] in
            guard let self, self.macroDiscards == discards else { return }
            self.startMacroRecording(ruleID: ruleID, actionID: actionID)
        }
    }

    func startMacroRecording(ruleID: UUID, actionID: UUID) {
        guard let macro = macro(ruleID: ruleID, actionID: actionID) else { return }
        discardMacroRecording()
        cancelRecording(silently: true)
        // One recording at a time, and one review: another window's goes.
        if let other = app.macroRecorder, other !== self { other.discardMacroRecording() }
        app.macroRecorder = self
        let result = app.run(.startMacroRecording(origin: macro.origin, room: Macro.maxSteps - macro.steps.count))
        switch result {
        case .macroRecordingStarted(let number):
            macroRecording = MacroRecordingTarget(number: number, ruleID: ruleID, actionID: actionID, origin: macro.origin)
        case .failed(let text), .denied(let text):
            // Said beside the button, not in the menu too.
            app.message = nil
            macroRecordingRefusal = (actionID, text)
        default:
            break
        }
    }

    func stopMacroRecording() {
        if let target = macroRecording { app.run(.stopMacroRecording(number: target.number)) }
    }

    /// The engine's result. Only the recording this editor waits for, and only while its action is still a macro.
    func macroRecorded(_ finished: MacroRecordingFinished) {
        guard let target = macroRecording, target.number == finished.number else { return }
        macroRecording = nil
        guard macro(ruleID: target.ruleID, actionID: target.actionID) != nil else { return }
        macroReview = MacroReview(id: target.number, ruleID: target.ruleID, actionID: target.actionID, origin: target.origin,
                                  base: finished.recording.steps, leftOut: finished.recording.leftOut,
                                  end: finished.recording.end)
        showRecordedSteps(finished.recording)
    }

    /// The list is a sheet of this editor's window, which lies behind the app the user recorded in. After Stop it comes to the
    /// front. Ended in any other way, the user may be typing: nothing takes the keyboard from them, a short note says it.
    private func showRecordedSteps(_ recording: MacroRecording) {
        // No window: a check.
        guard let window else { return }
        if recording.end == .stopped || NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else if let ended = recording.end.message {
            HUD.show(recording.steps.isEmpty ? ended : ended + " " + String(localized: "The recorded steps are waiting in Dexterity’s window.", comment: "Short note on screen when the recording of a macro ended by itself, after the sentence that says why. The list of steps is open in the Rules or Keyboard section."))
        }
    }

    /// Ends a recording under way and forgets what was recorded and not taken.
    func discardMacroRecording() {
        macroDiscards += 1
        let target = macroRecording
        macroRecording = nil
        macroReview = nil
        macroRecordingRefusal = nil
        if let target { app.run(.cancelMacroRecording(number: target.number)) }
    }

    /// The draft the recording or the review is for is gone, or is not a macro any more.
    func endStaleMacroRecording() {
        let target = macroRecording.map { ($0.ruleID, $0.actionID) } ?? macroReview.map { ($0.ruleID, $0.actionID) }
        if let target, macro(ruleID: target.0, actionID: target.1) == nil { discardMacroRecording() }
    }

    /// Another rule was chosen.
    func endMacroRecording(unlessFor ruleID: UUID?) {
        // Also one that was asked for and has not begun.
        macroDiscards += 1
        if let target = macroRecording?.ruleID ?? macroReview?.ruleID, target != ruleID { discardMacroRecording() }
    }

    func removeReviewedStep(at index: Int) {
        macroReview?.remove(at: index)
    }

    /// False: the steps cannot take these pauses, and nothing changed.
    @discardableResult
    func setReviewPauses(_ choice: MacroPauses) -> Bool {
        guard var review = macroReview, choice.apply(to: review.base) != nil else { return false }
        review.choice = choice
        review.failure = nil
        macroReview = review
        return true
    }

    /// Puts the reviewed steps after the ones of the draft. Only the editor's Save writes them.
    func useRecordedSteps() {
        guard let review = macroReview, var new = macro(ruleID: review.ruleID, actionID: review.actionID) else {
            return discardMacroRecording()
        }
        let steps = review.steps
        guard !steps.isEmpty else { return discardMacroRecording() }
        func hasClick(_ list: [MacroStep]) -> Bool { list.contains { if case .click = $0 { return true } else { return false } } }
        if new.origin != review.origin, hasClick(steps) {
            guard !hasClick(new.steps) else {
                macroReview?.failure = String(localized: "Clicks are now placed from somewhere else than when these steps were recorded. Choose “\(review.origin.title)” again, or discard them.", comment: "Review of a recorded macro: the picker Clicks are placed from was changed. The value is the choice it had.")
                return
            }
            new.origin = review.origin
        }
        new.steps += steps
        guard new.isStorable else {
            macroReview?.failure = String(localized: "These steps do not fit: a macro has at most 200 steps and 10 minutes of pauses.", comment: "Review of a recorded macro: the steps cannot be added.")
            return
        }
        macroReview = nil
        editMacro(ruleID: review.ruleID, actionID: review.actionID) { $0 = new }
    }
}
