import SwiftUI
import DexterityCore

/// The steps of "Play macro" (#114, ADR-0061): where clicks are placed from, the pauses, every step in plain words with its
/// values, and what a macro is. The list scrolls on its own and builds only the rows in view, so 200 steps stay fast and the
/// Save button stays where it is.
struct MacroEditorView: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID

    /// The height of the list: its rows up to this many, then it scrolls.
    private static let rowHeight: CGFloat = 62
    private static let shownRows = 5

    @State private var pauseSeconds = 0.5
    @State private var pauseRefused = false

    var body: some View {
        let macro = editor.macro(ruleID: ruleID, actionID: actionID) ?? Macro()
        VStack(alignment: .leading, spacing: 8) {
            Text("A macro is written in the rules file as plain text. It repeats places and does not look at the screen. Any key or click stops it.",
                 comment: "Under the action Play macro in the rule editor.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // The label above the choice where a narrow card has no room for both side by side.
            ViewThatFits(in: .horizontal) {
                originPicker(macro)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Clicks are placed from", comment: "Rule editor, action Play macro: a picker (front window, screen, or pointer).")
                    originPicker(macro).labelsHidden()
                }
            }

            pauses

            if !macro.steps.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(macro.steps.enumerated()), id: \.offset) { index, step in
                            MacroStepRow(ruleID: ruleID, actionID: actionID, index: index, step: step, steps: macro.steps)
                                .frame(minHeight: Self.rowHeight)
                            Divider()
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .frame(height: CGFloat(min(macro.steps.count, Self.shownRows)) * (Self.rowHeight + 1))
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
            }

            // One notice for the action, whatever step was recorded.
            if let notice = editor.notice(for: .macroKey(ruleID: ruleID, actionID: actionID, index: 0, steps: macro.steps)) {
                Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
            }

            ChipsLayout(spacing: 8) {
                Button(String(localized: "Add Key Press", comment: "Rule editor, action Play macro: adds a step that presses a key combination.")) {
                    editor.addMacroStep(ruleID: ruleID, actionID: actionID, .key)
                }
                Button(String(localized: "Add Click", comment: "Rule editor, action Play macro: adds a step that clicks.")) {
                    editor.addMacroStep(ruleID: ruleID, actionID: actionID, .click)
                }
                Button(String(localized: "Add Pause", comment: "Rule editor, action Play macro: adds a step that waits.")) {
                    editor.addMacroStep(ruleID: ruleID, actionID: actionID, .pause)
                }
            }
            .disabled(macro.steps.count >= Macro.maxSteps)
            MacroRecordRow(ruleID: ruleID, actionID: actionID, steps: macro.steps.count)
            Text("Steps: \(macro.steps.count) of \(Macro.maxSteps)", comment: "Rule editor, action Play macro: how many steps there are, and how many there may be.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func originPicker(_ macro: Macro) -> some View {
        Picker(String(localized: "Clicks are placed from", comment: "Rule editor, action Play macro: a picker (front window, screen, or pointer)."), selection: Binding(
            get: { macro.origin },
            set: { origin in editor.editMacro(ruleID: ruleID, actionID: actionID) { $0.origin = origin } }
        )) {
            ForEach(MacroOrigin.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        // The places being recorded are counted from the choice made before.
        .disabled(editor.macroRecording?.actionID == actionID)
    }

    /// Keep, leave out, or the same everywhere.
    private var pauses: some View {
        let choice = editor.macroPauseChoice(ruleID: ruleID, actionID: actionID)
        let steps = editor.macro(ruleID: ruleID, actionID: actionID)?.steps ?? []
        let same: Bool = { if case .same = choice { return true } else { return false } }()
        return VStack(alignment: .leading, spacing: 4) {
            Picker(String(localized: "Pauses", comment: "Rule editor, action Play macro: a picker of what happens with the pauses between the steps."), selection: Binding(
                get: { same ? 2 : choice == .leaveOut ? 1 : 0 },
                set: { tag in
                    afterEditing { choose(tag == 2 ? .same(seconds: pauseSeconds) : tag == 1 ? .leaveOut : .keep) }
                }
            )) {
                Text("Keep as they are", comment: "A choice of the picker Pauses of a macro.").tag(0)
                Text("Leave out", comment: "A choice of the picker Pauses of a macro: remove all pauses.").tag(1)
                Text("The same everywhere", comment: "A choice of the picker Pauses of a macro: one pause of the same length between every two steps.").tag(2)
            }
            // With nothing to press or click there is nothing to put pauses between.
            .disabled(steps.allSatisfy(\.isPause))
            if same {
                HStack {
                    TextField("Seconds", value: Binding(
                        get: { pauseSeconds },
                        set: { value in
                            // A refused one is not kept: the field shows what the steps have.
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
        .onChange(of: steps) { pauseRefused = false }
        .onAppear {
            if case .same(let seconds) = editor.macroPauseChoice(ruleID: ruleID, actionID: actionID) { pauseSeconds = seconds }
        }
    }

    @discardableResult
    private func choose(_ choice: MacroPauses) -> Bool {
        let done = editor.setMacroPauses(ruleID: ruleID, actionID: actionID, choice)
        pauseRefused = !done
        return done
    }
}

/// Ends editing first, so that a number still being typed goes into the step it was typed for; then `change` moves the
/// steps, on the next turn of the run loop (as Save does).
@MainActor
private func afterEditing(_ change: @escaping @MainActor () -> Void) {
    NSApp.keyWindow?.makeFirstResponder(nil)
    DispatchQueue.main.async { change() }
}

/// One step: its number and what it does, the buttons to move and remove it, and under them its values.
private struct MacroStepRow: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID
    let index: Int
    let step: MacroStep
    let steps: [MacroStep]

    @State private var showAppPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: "\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                title
                Spacer()
                Button { edit { $0.move(at: index, by: -1) } } label: {
                    Label("Move Up", systemImage: "chevron.up").labelStyle(.iconOnly)
                }
                .disabled(index == 0)
                .help("Move up")
                Button { edit { $0.move(at: index, by: 1) } } label: {
                    Label("Move Down", systemImage: "chevron.down").labelStyle(.iconOnly)
                }
                .disabled(index == steps.count - 1)
                .help("Move down")
                Button(role: .destructive) {
                    edit { $0.remove(at: index) }
                } label: {
                    Label(String(localized: "Remove step", comment: "Rule editor, action Play macro: a button that removes one step."), systemImage: "minus.circle").labelStyle(.iconOnly)
                }
                .help("Remove")
            }
            .buttonStyle(.borderless)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    values
                    Spacer(minLength: 0)
                    if step.takesApp { app }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) { values }
                    if step.takesApp {
                        HStack(spacing: 8) { app }
                    }
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private var title: Text {
        switch step {
        case .key: return Text("Key press", comment: "A step of a macro: a key combination is pressed.")
        case .click: return Text("Click", comment: "A step of a macro: a mouse click.")
        case .pause: return Text("Wait", comment: "A step of a macro: wait for some seconds.")
        }
    }

    private func edit(_ change: @escaping (inout Macro) -> Void) {
        afterEditing { editor.editMacro(ruleID: ruleID, actionID: actionID, change) }
    }

    private func change(_ change: (inout MacroStep) -> Void) {
        editor.editMacroStep(ruleID: ruleID, actionID: actionID, at: index, change)
    }

    private func click(_ change: (inout MacroClick) -> Void) {
        self.change { step in
            guard case .click(var click) = step else { return }
            change(&click)
            step = .click(click)
        }
    }

    @ViewBuilder private var values: some View {
        switch step {
        case .key(let combo, _):
            let target = RuleEditorSession.RecordingTarget.macroKey(ruleID: ruleID, actionID: actionID, index: index, steps: steps)
            if editor.isRecording(target) {
                RecordingStatus(prompt: String(localized: "Press the keys to send.", comment: "While recording the keys of a Press keys action."))
            } else {
                Group {
                    if combo.key.isEmpty { Text("Not set") } else { Text(verbatim: combo.title) }
                }
                .font(.body.monospaced())
                .foregroundStyle(combo.key.isEmpty ? .secondary : .primary)
                Button("Record") { editor.startRecording(target) }
                    .help("Press the keys this action should press")
            }

        case .click(let value):
            Picker("Button", selection: Binding(get: { value.button }, set: { button in click { $0.button = button } })) {
                ForEach(MouseKeyButton.allCases, id: \.self) { Text(verbatim: $0.macroTitle).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Picker(String(localized: "How many times", comment: "Rule editor, a click step of a macro: once, twice or three times."), selection: Binding(
                get: { value.count }, set: { count in click { $0.count = count } })) {
                ForEach(1...Macro.maxClickCount, id: \.self) { Text(verbatim: "\($0)×").tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            place("X", value.x) { x in click { $0.x = x } }
            place("Y", value.y) { y in click { $0.y = y } }

        case .pause(let seconds):
            TextField("Seconds", value: Binding(
                get: { seconds },
                set: { value in
                    change { step in
                        guard step.isPause else { return }
                        step = .pause(seconds: min(max(value, 0), Macro.maxPause))
                    }
                }),
                      format: .number.precision(.fractionLength(0...2)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 60)
            Text("s").foregroundStyle(.secondary)
        }
    }

    private func place(_ name: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 2) {
            Text(verbatim: name).foregroundStyle(.secondary)
            TextField(name, value: Binding(get: { value }, set: { set(min(max($0, -Macro.maxPlace), Macro.maxPlace)) }),
                      format: .number.precision(.fractionLength(0...1)).grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
        }
    }

    /// The app the step is for: any, or one that must be in front.
    @ViewBuilder private var app: some View {
        Button {
            showAppPicker = true
        } label: {
            if let bundleID = step.app {
                AppLabel(bundleID: bundleID).lineLimit(1)
            } else {
                Text("Any app", comment: "Rule editor, a step of a macro: the step is not for one app only.")
            }
        }
        .popover(isPresented: $showAppPicker, arrowEdge: .bottom) {
            AppPicker(excluding: []) { picked in
                change { $0 = $0.with(app: picked) }
                showAppPicker = false
            }
        }
        if step.app != nil {
            Button {
                change { $0 = $0.with(app: nil) }
            } label: {
                Label(String(localized: "Any app", comment: "Rule editor, a step of a macro: the step is not for one app only."), systemImage: "xmark.circle").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
        }
    }
}

private extension MacroStep {
    /// A key press and a click can be for one app; a wait is for none.
    var takesApp: Bool { !isPause }
}
