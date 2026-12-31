import AppKit
import Combine
import SwiftUI
import DexterityCore
import DexterityEngine

/// A rule with a "Play macro" action, not saved yet.
@MainActor
private func macroDraft(_ h: Harness, steps: [MacroStep] = []) -> (rule: UUID, action: UUID) {
    h.editor.newRule()
    guard let id = h.editor.selection else { h.expect(false, "no new draft"); return (UUID(), UUID()) }
    let action = DraftAction(action: .playMacro(macro: Macro(steps: steps)))
    h.editor.update(id) { draft in
        draft.name = "Macro"
        draft.setTrigger(.keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.ctrl])))
        draft.actions = [action]
    }
    return (id, action.id)
}

private func key(_ key: String) -> MacroStep { .key(combo: KeyCombo(key: key, modifiers: []), app: nil) }

/// The action "Play macro" in the rule editor (#114): the app's real `RuleEditorModel` on the engine of fakes.
let macroChecks: [Check] = [
    Check(name: "macro: steps are added, changed, moved and removed, and the rule is saved") { h in
        let (rule, action) = macroDraft(h)
        h.expect(h.editor.session.draft(for: rule)?.problems.isEmpty == false, "a macro with no step can be saved")
        for kind in MacroStepKind.allCases { h.editor.addMacroStep(ruleID: rule, actionID: action, kind) }
        h.editor.editMacroStep(ruleID: rule, actionID: action, at: 0) { $0 = key("a") }
        h.editor.editMacroStep(ruleID: rule, actionID: action, at: 1) { $0 = $0.with(app: "com.apple.Safari") }
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.move(at: 2, by: -1) }
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.origin = .screen }
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.remove(at: 1) }
        let expected = Macro(steps: [key("a"), .click(MacroClick(app: "com.apple.Safari"))], origin: .screen)
        h.expect(h.editor.macro(ruleID: rule, actionID: action) == expected, "wrong steps")
        h.editor.save(rule)
        h.expect(h.editor.state(rule) == .clean, "the rule did not save")
        h.expect(h.editor.session.savedRule(rule)?.actions == [.playMacro(macro: expected)], "another macro was saved")
    },

    Check(name: "macro: 200 steps and no more") { h in
        let (rule, action) = macroDraft(h, steps: Array(repeating: key("a"), count: 199))
        h.editor.addMacroStep(ruleID: rule, actionID: action, .click)
        h.editor.addMacroStep(ruleID: rule, actionID: action, .click)
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps.count == 200, "not 200 steps")
        h.editor.save(rule)
        h.expect(h.editor.state(rule) == .clean, "200 steps did not save")
    },

    Check(name: "macro: the three choices for pauses, and Keep puts them back") { h in
        let steps: [MacroStep] = [key("a"), .pause(seconds: 2), key("b")]
        let (rule, action) = macroDraft(h, steps: steps)
        @MainActor func now() -> [MacroStep]? { h.editor.macro(ruleID: rule, actionID: action)?.steps }
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .keep, "not Keep at first")
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .leaveOut), "leave out refused")
        h.expect(now() == [key("a"), key("b")], "pauses left in")
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .same(seconds: 0.5)), "same refused")
        h.expect(now() == [key("a"), .pause(seconds: 0.5), key("b")], "not the same pause")
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .same(seconds: 0.5), "the choice is not shown")
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .keep), "keep refused")
        h.expect(now() == steps, "the pauses did not come back")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .leaveOut)
        h.editor.addMacroStep(ruleID: rule, actionID: action, .key)
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .keep, "after an edit the steps are the new ones")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .keep)
        h.expect(now()?.count == 3, "an edit was undone by Keep")
    },

    Check(name: "macro: a choice of the pauses that changes no step still shows") { h in
        let (rule, action) = macroDraft(h, steps: [key("a")])
        var changes = 0
        let watch = h.editor.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        h.expect(h.editor.setMacroPauses(ruleID: rule, actionID: action, .same(seconds: 1)), "refused")
        h.expect(changes > 0, "the picker is not told")
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .same(seconds: 1), "the choice is lost")
    },

    Check(name: "macro: steps edited and edited back do not bring old pauses back") { h in
        let steps: [MacroStep] = [key("a"), .pause(seconds: 2), key("b")]
        let (rule, action) = macroDraft(h, steps: steps)
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .leaveOut)
        h.editor.addMacroStep(ruleID: rule, actionID: action, .click)
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.remove(at: 2) }
        h.expect(h.editor.macroPauseChoice(ruleID: rule, actionID: action) == .keep, "the old choice came back")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .keep)
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps == [key("a"), key("b")], "the old pauses came back")
        h.editor.setMacroPauses(ruleID: rule, actionID: action, .same(seconds: 1))
        h.editor.discardChanges(rule)
        h.expect(h.editor.macroPauseBases.isEmpty, "steps are kept after the changes were discarded")
    },

    Check(name: "macro: a recorded key goes into its step, and a change of the steps ends the recording") { h in
        let (rule, action) = macroDraft(h, steps: [key("a"), key("b")])
        @MainActor func steps() -> [MacroStep] { h.editor.macro(ruleID: rule, actionID: action)?.steps ?? [] }
        h.editor.startRecording(.macroKey(ruleID: rule, actionID: action, index: 1, steps: steps()))
        h.press(KeyCombo(key: "z", modifiers: [.cmd]))
        h.pump()
        h.expect(steps() == [key("a"), .key(combo: KeyCombo(key: "z", modifiers: [.cmd]), app: nil)], "not recorded into step 2")
        h.expect(h.editor.recording == nil, "still recording")
        h.editor.startRecording(.macroKey(ruleID: rule, actionID: action, index: 0, steps: steps()))
        h.editor.editMacro(ruleID: rule, actionID: action) { $0.move(at: 0, by: 1) }
        h.pump()
        h.expect(h.editor.recording == nil && !h.engineRecording, "the recording went on for other steps")
        let before = steps()
        h.press(KeyCombo(key: "q", modifiers: [.cmd]))
        h.pump()
        h.expect(steps() == before, "a key landed in a step it was not recorded for")
    },

    Check(name: "macro recording: the sign, the review, and only Use These Steps puts them into the draft") { h in
        let (rule, action) = macroDraft(h, steps: [key("a")])
        let signs = fakeSigns(h)
        h.editor.startMacroRecording(ruleID: rule, actionID: action)
        h.expect(h.editor.macroRecording != nil, "not recording: \(h.editor.macroRecordingRefusal?.message ?? "")")
        h.expect(signs.panels.count == 1 && h.fake.listensForMacro, "no sign, or nothing listens")
        h.fake.type("c", command: true)
        signs.refresh()
        h.expect(signs.content.steps == 1, "the sign does not count")
        signs.stopClicked()
        h.pump()
        h.expect(signs.panels.isEmpty && !h.fake.listensForMacro, "the sign or the tap stayed")
        h.expect(h.editor.macroRecording == nil, "still recording")
        h.expect(h.editor.macroReview?.steps == [.key(combo: KeyCombo(key: "c", modifiers: [.cmd]), app: "test.front")], "not the steps")
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps == [key("a")], "in the draft before the yes")
        h.editor.useRecordedSteps()
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps.count == 2, "not added after the steps there were")
        h.expect(h.editor.macroReview == nil, "the review stayed")
        h.expect(h.editor.session.savedRule(rule) == nil, "saved without Save")
    },

    Check(name: "macro recording: the review removes steps and changes pauses") { h in
        let (rule, action) = macroDraft(h)
        h.editor.macroReview = MacroReview(id: 1, ruleID: rule, actionID: action, origin: .window,
                                           base: [key("a"), .pause(seconds: 2), key("b"), .pause(seconds: 3), key("c")],
                                           leftOut: MacroLeftOut(), end: .stopped)
        h.editor.setReviewPauses(.same(seconds: 0.5))
        h.editor.removeReviewedStep(at: 2)
        h.expect(h.editor.macroReview?.steps == [key("a"), .pause(seconds: 0.5), key("c")], "wrong step removed")
        h.editor.setReviewPauses(.leaveOut)
        h.expect(h.editor.macroReview?.steps == [key("a"), key("c")], "pauses left in")
        h.editor.setReviewPauses(.keep)
        h.editor.removeReviewedStep(at: 1)
        h.expect(h.editor.macroReview?.steps == [key("a"), .pause(seconds: 3), key("c")], "a pause was not removed")
        h.editor.useRecordedSteps()
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps == [key("a"), .pause(seconds: 3), key("c")], "not used")
    },

    Check(name: "macro recording: discard, another rule, a removed action and a closed window forget everything") { h in
        let (rule, action) = macroDraft(h)
        let signs = fakeSigns(h)
        @MainActor func record(stop: Bool) {
            h.editor.selection = rule
            h.editor.startMacroRecording(ruleID: rule, actionID: action)
            h.fake.type("z")
            if stop { h.editor.stopMacroRecording() }
            h.pump()
        }
        @MainActor func expectNothing(_ what: String) {
            h.pump()
            h.expect(h.editor.macroRecording == nil && h.editor.macroReview == nil, "\(what): something is kept")
            h.expect(signs.panels.isEmpty && !h.fake.listensForMacro, "\(what): still listening")
            h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps.isEmpty != false, "\(what): in the draft")
        }
        record(stop: true)
        h.editor.discardMacroRecording()
        expectNothing("discard")
        record(stop: false)
        h.editor.discardMacroRecording()
        expectNothing("discard while recording")
        record(stop: false)
        h.editor.selection = nil
        expectNothing("another rule")
        // The button was clicked, and the rule left before the recording began.
        h.editor.selection = rule
        h.editor.requestMacroRecording(ruleID: rule, actionID: action)
        h.editor.selection = nil
        expectNothing("another rule before it began")
        record(stop: true)
        h.editor.newRule()
        expectNothing("a new rule during the review")
        record(stop: false)
        h.editor.update(rule) { draft in draft.actions = [] }
        expectNothing("the action removed")
        h.editor.update(rule) { draft in draft.actions = [DraftAction(id: action, action: .playMacro(macro: Macro(steps: [])))] }
        record(stop: false)
        h.editor.discardChanges(rule)
        expectNothing("the draft gone")
        // The window is closed: never shown, only told that it closes.
        let (second, secondAction) = macroDraft(h)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        h.editor.attachWindow(window)
        for stop in [false, true] {
            h.editor.startMacroRecording(ruleID: second, actionID: secondAction)
            h.fake.type("z")
            if stop { h.editor.stopMacroRecording() }
            h.pump()
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
            h.pump()
            h.expect(h.editor.macroRecording == nil && h.editor.macroReview == nil, "closed window: something is kept")
            h.expect(signs.panels.isEmpty && !h.fake.listensForMacro, "closed window: still listening")
        }
    },

    Check(name: "macro recording: every end of the engine brings a review, and a late one of another recording is dropped") { h in
        let (rule, action) = macroDraft(h)
        let signs = fakeSigns(h)
        @MainActor func ends(_ reason: MacroRecordingEnd, _ end: () -> Void) {
            h.editor.startMacroRecording(ruleID: rule, actionID: action)
            h.fake.type("a")
            end()
            h.pump()
            h.expect(h.editor.macroReview?.end == reason, "\(reason): \(String(describing: h.editor.macroReview?.end))")
            h.expect(h.editor.macroReview?.steps.count == 1, "\(reason): the steps before the end are lost")
            h.expect(signs.panels.isEmpty && !h.fake.listensForMacro, "\(reason): still listening")
            h.editor.discardMacroRecording()
        }
        ends(.paused) { h.app.run(.setPaused(paused: true)) }
        h.app.run(.setPaused(paused: false))
        ends(.secureInput) {
            h.fake.secureInput = true
            h.pump(0.3)
        }
        h.editor.startMacroRecording(ruleID: rule, actionID: action)
        h.expect(h.editor.macroRecording == nil && h.editor.macroRecordingRefusal != nil, "started with a password field")
        h.fake.secureInput = false
        ends(.changed) { h.app.run(.reloadConfig) }
        h.editor.startMacroRecording(ruleID: rule, actionID: action)
        let number = h.editor.macroRecording?.number ?? 0
        h.editor.macroRecorded(MacroRecordingFinished(number: number - 1, recording: MacroRecording(steps: [key("q")])))
        h.expect(h.editor.macroReview == nil && h.editor.macroRecording != nil, "a late result was taken")
        h.editor.discardMacroRecording()
    },

    Check(name: "macro recording: 200 steps end it, and a full macro does not start") { h in
        let (rule, action) = macroDraft(h, steps: Array(repeating: key("a"), count: 198))
        _ = fakeSigns(h)
        h.editor.startMacroRecording(ruleID: rule, actionID: action)
        for _ in 0..<5 { h.fake.type("b") }
        h.pump()
        h.expect(h.editor.macroReview?.end == .full && h.editor.macroReview?.steps.count == 2, "not the two that fit")
        h.editor.useRecordedSteps()
        h.expect(h.editor.macro(ruleID: rule, actionID: action)?.steps.count == 200, "not 200")
        h.editor.startMacroRecording(ruleID: rule, actionID: action)
        h.expect(h.editor.macroRecording == nil && h.editor.macroRecordingRefusal != nil, "a full macro recorded")
    },

    Check(name: "macro recording: no sign, no recording") { h in
        let (rule, action) = macroDraft(h)
        let signs = fakeSigns(h)
        signs.present = { _ in false }
        h.editor.startMacroRecording(ruleID: rule, actionID: action)
        h.expect(h.editor.macroRecording == nil && h.editor.macroRecordingRefusal != nil, "recording with no sign")
        h.expect(signs.panels.isEmpty && !h.fake.listensForMacro, "something stayed")
    },
]

/// The signs that are made but never shown.
@MainActor
private func fakeSigns(_ h: Harness) -> MacroSignWindows {
    let signs = h.app.macroSigns()
    // One sign per screen: the checks count them, so they give one screen whatever this Mac has connected.
    signs.screens = { Array(NSScreen.screens.prefix(1)) }
    signs.present = { _ in true }
    signs.announce = { _ in }
    return signs
}

/// Part of `AppCheck --render DIR`: the rule editor with a macro (made-up steps).
@MainActor
func renderMacroEditor(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let (rule, action) = macroDraft(harness, steps: [
        .key(combo: KeyCombo(key: "c", modifiers: [.cmd]), app: "com.apple.Safari"), .pause(seconds: 1.5),
        .click(MacroClick(button: .left, x: 240, y: 118, count: 2)), .key(combo: KeyCombo(key: "v", modifiers: [.cmd]), app: nil),
        .click(MacroClick(button: .right, x: -12, y: 2048))
    ])
    let size = NSSize(width: 640, height: 1250)
    let view = RuleDetailView(ruleID: rule)
        .environmentObject(harness.editor)
        .environmentObject(harness.app)
        .environmentObject(InstalledApps())
        .environment(\.locale, Loc.locale)
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    let editorResult = draw(view, size: size, dark: dark, harness: harness,
                            to: directory, name: "macro-editor-\(language)")
    var leftOut = MacroLeftOut()
    (leftOut.drags, leftOut.modifiedClicks, leftOut.repeats, leftOut.unplaced) = (1, 2, 12, 1)
    let review = MacroReview(id: 1, ruleID: rule, actionID: action, origin: .window, base: [
        .key(combo: KeyCombo(key: "c", modifiers: [.cmd]), app: "com.apple.Safari"), .pause(seconds: 1.5),
        .click(MacroClick(button: .left, x: 240, y: 118, count: 2, app: "com.apple.Safari")), .pause(seconds: 0.6),
        .key(combo: KeyCombo(key: "v", modifiers: [.cmd]), app: "com.apple.Safari")
    ], leftOut: leftOut, end: .secureInput, failure: nil)
    harness.editor.macroReview = review
    let reviewSize = NSSize(width: 500, height: 640)
    let reviewView = MacroReviewView(review: review)
        .environmentObject(harness.editor)
        .environmentObject(InstalledApps())
        .environment(\.locale, Loc.locale)
        .frame(width: reviewSize.width, height: reviewSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
    return editorResult + draw(reviewView, size: reviewSize, dark: dark, harness: harness,
                               to: directory, name: "macro-review-\(language)")
}

@MainActor
private func draw(_ view: some View, size: NSSize, dark: Bool, harness: Harness, to directory: String, name: String) -> Int32 {
    let host = NSHostingView(rootView: view)
    // Never ordered in: only a place for the views to be laid out and drawn.
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    for _ in 0..<5 {
        host.layoutSubtreeIfNeeded()
        harness.pump(0.1)
    }
    guard let rep = pictureRep(size) else { return 1 }
    host.cacheDisplay(in: host.bounds, to: rep)
    let name = name + (dark ? "-dark" : "")
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        print("drawn \(name)")
    }
    window.contentView = nil
    return 0
}
