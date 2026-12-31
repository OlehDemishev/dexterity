import SwiftUI
import DexterityCore

/// What was just recorded, in the words of the editor, before it goes into the draft (#114, ADR-0061 part 2). A thin view:
/// `RuleEditorModel` does the work.
struct MacroReviewView: View {
    @EnvironmentObject var editor: RuleEditorModel
    let review: MacroReview

    @State private var pauseSeconds = 0.5
    @State private var pauseRefused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recorded Steps", comment: "Title of the list shown after recording a macro.")
                .font(.headline)
            if let ended = review.end.message {
                Text(verbatim: ended).fixedSize(horizontal: false, vertical: true)
            }
            if !review.leftOut.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Left out:", comment: "Review of a recorded macro: heading of what was not made a step.")
                    ForEach(review.leftOut.sentences, id: \.self) { sentence in
                        Text(verbatim: "• " + sentence).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            if review.steps.isEmpty {
                Text("Nothing was recorded.", comment: "Review of a recorded macro: there are no steps.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                pauses
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(review.steps.enumerated()), id: \.offset) { index, step in
                            row(index, step).padding(.vertical, 4)
                            Divider()
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .frame(height: 260)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                Text("These steps will stand in the rules file as plain text.", comment: "Review of a recorded macro, above the buttons.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure = review.failure {
                Label(failure, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Discard", role: .destructive) {
                    editor.discardMacroRecording()
                }
                .keyboardShortcut(.cancelAction)
                if !review.steps.isEmpty {
                    Button(String(localized: "Use These Steps", comment: "Review of a recorded macro: add the steps to the rule's macro.")) {
                        editor.useRecordedSteps()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 500)
        // Other steps: what was refused before may fit now.
        .onChange(of: review.steps) { pauseRefused = false }
    }

    private var pauses: some View {
        let same: Bool = { if case .same = review.choice { return true } else { return false } }()
        return VStack(alignment: .leading, spacing: 4) {
            Picker(String(localized: "Pauses", comment: "Rule editor, action Play macro: a picker of what happens with the pauses between the steps."), selection: Binding(
                get: { same ? 2 : review.choice == .leaveOut ? 1 : 0 },
                set: { choose($0 == 2 ? .same(seconds: pauseSeconds) : $0 == 1 ? .leaveOut : .keep) }
            )) {
                Text("Keep as they are", comment: "A choice of the picker Pauses of a macro.").tag(0)
                Text("Leave out", comment: "A choice of the picker Pauses of a macro: remove all pauses.").tag(1)
                Text("The same everywhere", comment: "A choice of the picker Pauses of a macro: one pause of the same length between every two steps.").tag(2)
            }
            if same {
                HStack {
                    TextField("Seconds", value: Binding(
                        get: { pauseSeconds },
                        set: { value in
                            let seconds = min(max(value, 0), Macro.maxPause)
                            if choose(.same(seconds: seconds)) { pauseSeconds = seconds }
                        }), format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                    Text("s").foregroundStyle(.secondary)
                }
            }
            if pauseRefused {
                Label(String(localized: "These pauses do not fit: a macro has at most 200 steps and 10 minutes of pauses.", comment: "Rule editor, action Play macro: the chosen pauses cannot be put in."), systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @discardableResult
    private func choose(_ choice: MacroPauses) -> Bool {
        let done = editor.setReviewPauses(choice)
        pauseRefused = !done
        return done
    }

    private func row(_ index: Int, _ step: MacroStep) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
            switch step {
            case .key(let combo, _):
                Text("Key press", comment: "A step of a macro: a key combination is pressed.")
                Text(verbatim: combo.title).font(.body.monospaced())
            case .click(let click):
                Text(verbatim: "\(click.button.macroTitle) \(click.count)×")
                Text(verbatim: "X \(Int(click.x.rounded())), Y \(Int(click.y.rounded()))").monospacedDigit().foregroundStyle(.secondary)
            case .pause(let seconds):
                Text("Wait", comment: "A step of a macro: wait for some seconds.")
                Text(verbatim: seconds.formatted(.number.precision(.fractionLength(0...2)).locale(Loc.locale)))
                Text("s")
            }
            Spacer()
            if let app = step.app { AppLabel(bundleID: app).lineLimit(1) }
            Button {
                editor.removeReviewedStep(at: index)
            } label: {
                Label(String(localized: "Remove step", comment: "Rule editor, action Play macro: a button that removes one step."), systemImage: "minus.circle").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Remove")
        }
    }
}

/// "Record", under the steps of a macro: what it will do, said before it starts.
struct MacroRecordRow: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID
    let steps: Int

    var body: some View {
        let recording = editor.macroRecording?.actionID == actionID
        VStack(alignment: .leading, spacing: 4) {
            if recording {
                HStack {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                    Text("Recording. Switch to the app and do it there.", comment: "Rule editor, action Play macro: while the macro is being recorded.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Stop") { editor.stopMacroRecording() }
                }
            } else {
                Button(String(localized: "Record Macro", comment: "Rule editor, action Play macro: a button that starts writing down the user's keys and clicks as steps.")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    editor.requestMacroRecording(ruleID: ruleID, actionID: actionID)
                }
                .disabled(steps >= Macro.maxSteps)
                Text("Switch to the app and do it there: keys and clicks are written down until you click Stop, for at most 60 seconds.", comment: "Rule editor, action Play macro: under the button Record.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Password fields end the recording. A password typed where macOS does not hide it, for example in Terminal, is recorded.", comment: "Rule editor, action Play macro: under the button Record Macro.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if steps > 0, steps < Macro.maxSteps {
                    Text("New steps are added after these. Steps there is room for: \(Macro.maxSteps - steps).", comment: "Rule editor, action Play macro: under the button Record, when the macro has steps already.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let refusal = editor.macroRecordingRefusal, refusal.actionID == actionID {
                Label(refusal.message, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .scaledSheet(item: Binding(
            get: { editor.macroReview?.actionID == actionID ? editor.macroReview : nil },
            set: { if $0 == nil, editor.macroReview?.actionID == actionID { editor.discardMacroRecording() } }
        )) { review in
            MacroReviewView(review: review)
                .environmentObject(editor)
                .environmentObject(editor.apps)
        }
    }
}
