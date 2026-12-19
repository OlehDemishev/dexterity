import SwiftUI
import DexterityCore

/// "Do": the actions in order, parameters edited in place, reorder and remove, add from a searchable list.
struct ActionListEditor: View {
    let ruleID: UUID
    @Binding var draft: RuleDraft

    @State private var showPicker = false

    var body: some View {
        ForEach(Array(draft.actions.enumerated()), id: \.element.id) { index, item in
            ActionRow(
                ruleID: ruleID,
                item: item,
                isFirst: index == 0,
                isLast: index == draft.actions.count - 1,
                action: Binding(
                    get: { item.action },
                    set: { newValue in draft.updateAction(id: item.id) { _ in newValue } }
                ),
                move: { offset in draft.moveAction(id: item.id, by: offset) },
                remove: { draft.removeAction(id: item.id) }
            )
        }
        .onMove { draft.moveActions(fromOffsets: $0, toOffset: $1) }

        Button("Add Action…") { showPicker = true }
            .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                ActionPicker(trigger: draft.trigger) { kind in
                    draft.addAction(kind)
                    showPicker = false
                }
            }
    }
}

private struct ActionRow: View {
    let ruleID: UUID
    let item: DraftAction
    let isFirst: Bool
    let isLast: Bool
    @Binding var action: Action
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        let kind = action.kind
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(kind.title, systemImage: kind.symbol)
                Spacer()
                ActionParameterInline(ruleID: ruleID, actionID: item.id, action: $action)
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
                    Label("Remove \(kind.title)", systemImage: "minus.circle").labelStyle(.iconOnly)
                }
                .help("Remove")
            }
            .buttonStyle(.borderless)

            ActionParameterBlock(ruleID: ruleID, actionID: item.id, action: $action)
        }
        .padding(.vertical, 2)
    }
}

/// Parameters that fit on the action's own line: pickers, the app, the keys, a short text.
private struct ActionParameterInline: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    let actionID: UUID
    @Binding var action: Action

    @State private var showAppPicker = false

    var body: some View {
        switch action.kind.parameter {
        case .snapPosition:
            Picker("Position", selection: Binding(
                get: { action.snapPosition ?? .leftHalf },
                set: { action = action.withSnapPosition($0) }
            )) {
                ForEach(SnapPosition.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()

        case .systemCommand:
            Picker("Command", selection: Binding(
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
            .buttonStyle(.bordered)
            .popover(isPresented: $showAppPicker, arrowEdge: .bottom) {
                AppPicker(excluding: []) { picked in
                    action = action.withTextParameter(picked)
                    showAppPicker = false
                }
            }

        case .keyCombo:
            let target = RuleEditorSession.RecordingTarget.keys(ruleID: ruleID, actionID: actionID)
            let combo = action.keyCombo
            Group {
                if let combo, !combo.key.isEmpty { Text(combo.title) } else { Text("Not set") }
            }
                .font(.body.monospaced())
                .foregroundStyle(combo?.key.isEmpty == false ? .primary : .secondary)
            if !editor.isRecording(target) {
                Button("Record") { editor.startRecording(target) }
                    .buttonStyle(.bordered)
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

        case .url, .text, .shellCommand, .appleScript, .none:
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
