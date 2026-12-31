import SwiftUI
import DexterityCore

/// "Do": the actions in order, parameters edited in place, reorder (buttons or drag) and remove, add from a searchable list.
/// Each action is a box of its own, so it looks the same in the rule editor and in the Keyboard section.
struct ActionListEditor: View {
    let ruleID: UUID
    @Binding var draft: RuleDraft

    @State private var showPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(draft.actions.enumerated()), id: \.element.id) { index, item in
                ActionRow(
                    ruleID: ruleID,
                    item: item,
                    number: index + 1,
                    isFirst: index == 0,
                    isLast: index == draft.actions.count - 1,
                    action: Binding(
                        get: { item.action },
                        set: { newValue in draft.updateAction(id: item.id) { _ in newValue } }
                    ),
                    move: { offset in draft.moveAction(id: item.id, by: offset) },
                    remove: { draft.removeAction(id: item.id) }
                )
                // Dropped on another action, it takes that one's place.
                .dropDestination(for: String.self) { dropped, _ in
                    // Both looked up now: the rule may have been read again during the drag.
                    guard let from = draft.actions.firstIndex(where: { dropped.first == $0.id.uuidString }),
                          let to = draft.actions.firstIndex(where: { $0.id == item.id }), from != to else { return false }
                    draft.moveActions(fromOffsets: [from], toOffset: from < to ? to + 1 : to)
                    return true
                }
            }

            Button("Add Action…") { showPicker = true }
                .buttonStyle(LookButtonStyle())
                .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
                    ActionPicker(trigger: draft.trigger) { kind in
                        draft.addAction(kind)
                        showPicker = false
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ActionRow: View {
    let ruleID: UUID
    let item: DraftAction
    let number: Int
    let isFirst: Bool
    let isLast: Bool
    @Binding var action: Action
    let move: (Int) -> Void
    let remove: () -> Void
    /// "Set variable": whether the user chose "Another value". Its own state: derived from the text, typing "on" would jump to On.
    @State private var valueChoice: VariableValueChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The parameter beside the title when there is room, else under it.
            LookWrappingRow(spacing: 10) {
                title
                HStack(spacing: 10) { parameter }
                buttons
            }

            ActionParameterBlock(ruleID: ruleID, actionID: item.id, action: $action, valueChoice: $valueChoice)
        }
        .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 8))
        .lookOutline(radius: 9)
    }

    /// The number, symbol and name of the action: what it is dragged by.
    private var title: some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(number)")
                .font(.system(size: 12))
                .foregroundStyle(Look.quiet)
                .monospacedDigit()
            Image(systemName: action.kind.symbol)
                .foregroundStyle(Look.accentText)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(verbatim: action.kind.title)
                .font(.system(size: 13))
                .foregroundStyle(Look.text)
        }
        .contentShape(Rectangle())
        .draggable(item.id.uuidString)
        .accessibilityElement(children: .combine)
    }

    private var parameter: some View {
        ActionParameterInline(ruleID: ruleID, actionID: item.id, action: $action, valueChoice: $valueChoice)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button { move(-1) } label: {
                Label("Move Up", systemImage: "chevron.up").labelStyle(.iconOnly)
            }
            .disabled(isFirst)
            .help("Move up")
            Button { move(1) } label: {
                Label("Move Down", systemImage: "chevron.down").labelStyle(.iconOnly)
            }
            .disabled(isLast)
            .help("Move down")
            Button(role: .destructive) { remove() } label: {
                Label("Remove \(action.kind.title)", systemImage: "minus").labelStyle(.iconOnly)
            }
            .help("Remove")
        }
        .buttonStyle(LookButtonStyle(square: true))
    }
}

/// Parameters that fit on the action's own line: pickers, the app, the keys, a short text.
private struct ActionParameterInline: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID
    @Binding var action: Action
    @Binding var valueChoice: VariableValueChoice?

    @State private var showAppPicker = false

    var body: some View {
        switch action.kind.parameter {
        case .windowLayout:
            if editor.windowLayoutNames.isEmpty {
                Text("Save a layout in the section Windows first.", comment: "Editor of the action that restores a window layout: there is none yet.")
                    .foregroundStyle(.secondary)
            } else {
                Picker(selection: Binding(get: { action.layoutName ?? "" }, set: { action = action.withLayoutName($0) })) {
                    if !editor.windowLayoutNames.contains(action.layoutName ?? "") {
                        Text("Choose a layout", comment: "Editor of the action that restores a window layout: none is chosen.").tag(action.layoutName ?? "")
                    }
                    ForEach(editor.windowLayoutNames, id: \.self) { Text(verbatim: $0).tag($0) }
                } label: {
                    Text("Layout", comment: "Editor of the action that restores a window layout: picker label.")
                }
                .labelsHidden()
            }
        case .gridArea:
            GridAreaPicker(area: action.gridArea ?? GridArea()) { action = action.withGridArea($0) }
        case .snapPosition:
            Picker("Position", selection: Binding(
                get: { action.snapPosition ?? .leftHalf },
                set: { action = action.withSnapPosition($0) }
            )) {
                ForEach(SnapPosition.groups, id: \.self) { group in
                    if group != SnapPosition.groups.first { Divider() }
                    ForEach(group, id: \.self) { Text($0.title).tag($0) }
                }
            }
            .labelsHidden()
            .fixedSize()

        case .systemCommand:
            // Hidden label. Not "Command": that text is the name of the ⌘ key.
            Picker(action.kind.title, selection: Binding(
                get: { action.systemCommand ?? .missionControl },
                set: { action = action.withSystemCommand($0) }
            )) {
                ForEach(SystemCommand.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()

        case .app:
            let bundleID = action.textParameter ?? ""
            Button {
                showAppPicker = true
            } label: {
                if bundleID.isEmpty {
                    Text("Choose App…")
                } else {
                    AppLabel(bundleID: bundleID)
                }
            }
            .buttonStyle(LookButtonStyle(kind: .field))
            .scaledPopover(isPresented: $showAppPicker, arrowEdge: .bottom) {
                AppPicker(excluding: []) { picked in
                    action = action.withTextParameter(picked)
                    showAppPicker = false
                }
            }

        case .keyCombo:
            let target = RuleEditorSession.RecordingTarget.keys(ruleID: ruleID, actionID: actionID)
            let combo = action.keyCombo
            if let combo, !combo.key.isEmpty {
                LookKeyCap(text: combo.title)
            } else {
                Text("Not set").foregroundStyle(Look.quiet)
            }
            if !editor.isRecording(target) {
                Button("Record") { editor.startRecording(target) }
                    .buttonStyle(LookButtonStyle())
                    .help("Press the keys this action should press")
            }

        case .seconds:
            let seconds = Binding(
                get: { action.seconds ?? 0.5 },
                set: { action = action.withSeconds($0) }
            )
            TextField("Seconds", value: seconds, format: .number.precision(.fractionLength(0...2)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 60)
            Stepper("Seconds", value: seconds, in: ActionCatalog.minDelay...ActionCatalog.maxDelay, step: 0.1)
                .labelsHidden()
            Text("s").foregroundStyle(.secondary)

        case .level:
            Picker("Level", selection: Binding(
                get: { action.systemLevel ?? .brightness },
                set: { action = action.withSystemLevel($0) }
            )) {
                ForEach(SystemLevel.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()

        case .windowPick:
            // What it switches between, then how it ends, in plain words (ADR-0044, #90).
            Picker("What it switches", selection: Binding(
                get: { action.windowStyle ?? .windows },
                set: { action = action.withWindowStyle($0) }
            )) {
                ForEach(WindowSwitchStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Picker("How it ends", selection: Binding(
                get: { action.windowPick ?? .lift },
                set: { action = action.withWindowPick($0) }
            )) {
                ForEach(WindowSwitchPick.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()

        case .variableValue:
            // On, Off, or a value of one's own, which is typed under the action (#108).
            Picker("Set to", selection: Binding(
                get: {
                    let value = action.variableValue ?? VariableRules.on
                    return valueChoice?.kind(showing: value) ?? VariableValueChoice(value: value).kind
                },
                set: { kind in
                    var choice = valueChoice ?? VariableValueChoice(value: action.variableValue ?? VariableRules.on)
                    action = action.withVariableValue(choice.pick(kind, current: action.variableValue ?? ""))
                    valueChoice = choice
                }
            )) {
                Text("On", comment: "A variable is set to on (the action “Set variable”).").tag(VariableValueChoice.Kind.on)
                Text("Off", comment: "A variable is set to off (the action “Set variable”).").tag(VariableValueChoice.Kind.off)
                Text("Another value", comment: "A variable is set to a value of the user's own, typed next to it (the action “Set variable”).").tag(VariableValueChoice.Kind.other)
            }
            .labelsHidden()
            .fixedSize()

        case .keepAwake:
            Picker(action.kind.title, selection: Binding(
                get: { action.keepAwakeRequest ?? .untilOff },
                set: { action = action.withKeepAwakeRequest($0) }
            )) {
                ForEach(KeepAwakeRequest.allCases, id: \.self) { Text($0.choiceTitle).tag($0) }
            }
            .labelsHidden()
            .fixedSize()

        case .keyComboList, .macro, .variableName, .url, .text, .shellCommand, .appleScript, .layout, .none:
            EmptyView()
        }
    }
}

/// Parameters that need room of their own, under the action's line: links, text, scripts, recording.
private struct ActionParameterBlock: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID
    @Binding var action: Action
    @Binding var valueChoice: VariableValueChoice?

    private var text: Binding<String> {
        Binding(get: { action.textParameter ?? "" }, set: { action = action.withTextParameter($0) })
    }

    var body: some View {
        switch action.kind.parameter {
        case .url:
            TextField("Link", text: text, prompt: Text(verbatim: "https://example.com"))
                .labelsHidden()
        case .text:
            TextField("Text", text: text, prompt: Text("Text to show"))
                .labelsHidden()
        case .shellCommand, .appleScript:
            TextEditor(text: text)
                .font(.body.monospaced())
                .frame(minHeight: 60, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                .accessibilityLabel(action.kind == .runShell ? Text("Shell command") : Text(verbatim: "AppleScript"))
        case .windowPick:
            // Said honestly under the choice: apps, not windows, and what a forced stop can leave behind (#90).
            if let note = action.windowStyle?.note {
                Label(note, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .layout:
            // On a line of its own: the id of a layout that is not switched on is long, and beside the title it left the
            // title no room. The layouts switched on, by macOS's names; one named by the rule that is not among them stays.
            let target = action.layoutTarget ?? .next
            Picker("Keyboard layout", selection: Binding(
                get: { target },
                set: { action = action.withLayoutTarget($0) }
            )) {
                Text("Next", comment: "Picker of the action Switch keyboard layout: the next layout in the list.").tag(KeyboardLayoutTarget.next)
                Text("Previous", comment: "Picker of the action Switch keyboard layout: the layout selected before the present one.").tag(KeyboardLayoutTarget.previous)
                Divider()
                ForEach(editor.layouts) { Text(verbatim: $0.name).tag(KeyboardLayoutTarget.chosen(id: $0.id)) }
                if case .chosen(let id) = target, !editor.layouts.contains(where: { $0.id == id }) {
                    Text("Not switched on: \(id)", comment: "Picker of the action Switch keyboard layout: the layout the rule names is not switched on in System Settings now. The value is its identifier, e.g. com.apple.keylayout.US.")
                        .tag(target)
                }
            }
            if case .chosen(let id) = target, editor.layouts.first(where: { $0.id == id })?.composes == true {
                Label(String(localized: "This input method composes text: macOS may finish the switch only after a click in the text.", comment: "Note under the action Switch keyboard layout, for an input method such as Chinese, Japanese or Korean."), systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .keyComboList:
            PressKeysList(ruleID: ruleID, actionID: actionID, action: $action)
        case .macro:
            MacroEditorView(ruleID: ruleID, actionID: actionID)
        case .variableValue:
            VariableNameField(ruleID: ruleID, name: Binding(
                get: { action.variableName ?? "" }, set: { action = action.withVariableName($0) }))
            if (valueChoice?.kind(showing: action.variableValue ?? "") ?? VariableValueChoice(value: action.variableValue ?? "").kind) == .other {
                TextField("Value", text: Binding(
                    get: { action.variableValue ?? "" },
                    set: { text in
                        // Typing keeps "Another value" chosen, whatever the text is, until On or Off is picked.
                        var choice = valueChoice ?? VariableValueChoice(value: text)
                        choice.edited(to: text)
                        valueChoice = choice
                        action = action.withVariableValue(text)
                    }),
                          prompt: Text("Value", comment: "Prompt of a condition's value field in the rule editor."))
                    .labelsHidden()
            }
        case .variableName:
            VariableNameField(ruleID: ruleID, name: Binding(
                get: { action.variableName ?? "" }, set: { action = action.withVariableName($0) }))
        case .keyCombo:
            let target = RuleEditorSession.RecordingTarget.keys(ruleID: ruleID, actionID: actionID)
            if editor.isRecording(target) {
                RecordingStatus(prompt: String(localized: "Press the keys to send.", comment: "While recording the keys of a Press keys action."))
            } else if let notice = editor.notice(for: target) {
                Label(notice, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }
}

/// The searchable action list. Return picks the first match.
private struct ActionPicker: View {
    /// The rule's trigger: Adjust level and Switch windows are offered only under one that follows the fingers.
    let trigger: Trigger?
    let pick: (ActionKind) -> Void

    @State private var query = ""

    var body: some View {
        let results = ActionCatalog.search(query, trigger: trigger)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search actions", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = results.first { pick(first) } }

            List {
                ForEach(ActionKind.Category.allCases, id: \.self) { category in
                    let kinds = results.filter { $0.category == category }
                    if !kinds.isEmpty {
                        Section(category.title) {
                            ForEach(kinds, id: \.self) { kind in
                                Button {
                                    pick(kind)
                                } label: {
                                    Label(kind.title, systemImage: kind.symbol)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(10)
        .frame(width: 300, height: 380)
    }
}

/// The keys of "Press several keys" (#108, ADR-0053): each one recorded on its own, in the order they are pressed, at most 32.
private struct PressKeysList: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID
    @Binding var action: Action

    var body: some View {
        let combos = action.keyCombos ?? []
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(combos.enumerated()), id: \.offset) { index, combo in
                let target = RuleEditorSession.RecordingTarget.keyInSequence(ruleID: ruleID, actionID: actionID, index: index, keys: combos)
                HStack {
                    Text(verbatim: "\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                    if editor.isRecording(target) {
                        RecordingStatus(prompt: String(localized: "Press the keys to send.", comment: "While recording the keys of a Press keys action."))
                    } else {
                        Group {
                            if combo.key.isEmpty { Text("Not set") } else { Text(combo.title) }
                        }
                        .font(.body.monospaced())
                        .foregroundStyle(combo.key.isEmpty ? .secondary : .primary)
                        Spacer()
                        Button("Record") { editor.startRecording(target) }
                            .buttonStyle(LookButtonStyle())
                            .help("Press the keys this action should press")
                        Button(role: .destructive) {
                            // A key being recorded belongs to the list as it was: end it before the list changes.
                            editor.cancelRecording(silently: true)
                            var list = combos
                            list.remove(at: index)
                            action = action.withKeyCombos(list)
                        } label: {
                            Label("Remove key", systemImage: "minus.circle").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                }
            }
            // One notice for the action, whatever list it was recorded for.
            if let notice = editor.notice(for: .keyInSequence(ruleID: ruleID, actionID: actionID, index: 0, keys: combos)) {
                Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
            }
            if combos.count < VariableRules.maxPressedKeys {
                Button("Add Key") {
                    editor.cancelRecording(silently: true)
                    action = action.withKeyCombos(combos + [KeyCombo(key: "", modifiers: [])])
                }
                .buttonStyle(LookButtonStyle())
                .help(Text("Add another key to press after these, up to 32", comment: "Help tag of Add Key in the action Press several keys."))
            }
        }
    }
}
