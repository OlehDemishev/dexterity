import SwiftUI
import DexterityCore

/// "When": the trigger, picked from a searchable list or recorded.
struct TriggerField: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    @Binding var trigger: Trigger?
    /// A click rule keeps back the normal click (#56). Nil where there is no rule draft (nothing to keep back).
    var suppressClick: Binding<Bool>? = nil

    @State private var showPicker = false

    private var target: RuleEditorSession.RecordingTarget { .trigger(ruleID: ruleID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    showPicker = true
                } label: {
                    if let trigger {
                        Label(trigger.title, systemImage: TriggerCatalog.symbol(for: trigger))
                    } else {
                        Label("Choose Trigger…", systemImage: "hand.tap")
                    }
                }
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                    TriggerPicker { picked in
                        // A pick replaces whatever was being recorded for this trigger.
                        if editor.isRecording(target) { editor.cancelRecording(silently: true) }
                        trigger = picked
                        showPicker = false
                    } record: {
                        showPicker = false
                        editor.startRecording(target)
                    }
                }
                .help("Pick a gesture from the list")

                Spacer()

                if !editor.isRecording(target) {
                    Button {
                        editor.startRecording(target)
                    } label: {
                        Label("Record", systemImage: "record.circle")
                    }
                    .help("Do the gesture or press the key combo instead of picking it")
                }
            }

            // Where on the trackpad a tap counts (#19). A recorded tap arrives without a zone: whole trackpad.
            if let tap = trigger, tap.acceptsTapZone {
                Picker("Where", selection: Binding(
                    get: { tap.tapZone },
                    set: { trigger = tap.withTapZone($0) }
                )) {
                    ForEach(TriggerCatalog.tapZoneChoices, id: \.self) { zone in
                        Text(TriggerCatalog.tapZoneTitle(zone)).tag(zone)
                        if zone == nil || zone == .lower || zone == .bottomRight || zone == .rightEdge { Divider() }
                    }
                }
                .help("A tap in a smaller zone wins over a tap rule for a larger one")

                if tap.isClick || tap.isForceClick {
                    ClickOptions(trigger: $trigger, click: tap, suppressClick: suppressClick)
                } else {
                    // A recorded tap is a single tap: make it a double tap here (#55).
                    Toggle(isOn: Binding(
                        get: { tap.isDoubleTap },
                        set: { trigger = tap.withDoubleTap($0) }
                    )) {
                        Text("Double tap", comment: "Rule editor: a checkbox under a tap trigger; on, the rule wants two quick taps instead of one.")
                    }
                    .help(Text("Two quick taps with the same fingers. While a double-tap rule is on, a single tap with as many fingers waits a moment for the second one.", comment: "Tooltip of the Double tap checkbox in the rule editor."))
                }
            }

            if editor.isRecording(target) {
                RecordingStatus(prompt: String(localized: "Do a gesture on the trackpad or press a key combo.", comment: "While recording a rule's trigger."))
            } else if let notice = editor.notice(for: target) {
                Label(notice, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The options of a click trigger (#56): Force Click instead of the click, and whether the click itself still
/// happens. Clicks are picked from the list, never recorded.
private struct ClickOptions: View {
    @Binding var trigger: Trigger?
    let click: Trigger
    let suppressClick: Binding<Bool>?

    var body: some View {
        Toggle(isOn: Binding(
            get: { click.isForceClick },
            set: { trigger = click.withForceClick($0) }
        )) {
            Text("Force Click", comment: "Rule editor: a checkbox under a click trigger; on, the rule wants a Force Click (press the trackpad, then press harder) instead of a click. Use the macOS name.")
        }
        .help(Text("Press the trackpad until it clicks, then press harder until it clicks again. Needs a trackpad with Force Touch.", comment: "Tooltip of the Force Click checkbox in the rule editor. Use the macOS terms Force Touch and Force Click."))

        if let suppressClick, click.isClick {
            Toggle(isOn: suppressClick) {
                Text("Instead of the normal click", comment: "Rule editor: a checkbox under a click trigger; on, the rule runs instead of the click (the app under the pointer gets no click).")
            }
            .help(Text("On: the rule runs when the trackpad goes down, and the app under the pointer gets no click. Off: the click happens as usual, and the rule runs when the trackpad comes back up. Dexterity's own windows always get their clicks.", comment: "Tooltip of the “Instead of the normal click” checkbox in the rule editor."))
        }
    }
}

/// While a recording runs: what to do, how long is left, and how to cancel.
struct RecordingStatus: View {
    @EnvironmentObject var editor: RuleEditorModel
    let prompt: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt)
                TimelineView(.periodic(from: editor.recordingStarted, by: 1)) { context in
                    let left = max(0, Int((TriggerRecording.defaultTimeout - context.date.timeIntervalSince(editor.recordingStarted)).rounded(.up)))
                    Text("Recording… \(left) s left. Press Esc to cancel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            // One element for the texts, read once: the countdown changes every second and is not read.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(prompt + " " + String(localized: "Recording for up to \(Int(TriggerRecording.defaultTimeout)) seconds. Press Escape to cancel.", comment: "Read by VoiceOver while recording a trigger, after what to do. The value is a number of seconds (10)."))
            Spacer()
            // Esc normally reaches the engine and cancels there; this button also works without the keyboard module.
            Button("Cancel") { editor.cancelRecording() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(8)
        .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The searchable trigger list. Return picks the first match.
private struct TriggerPicker: View {
    let pick: (Trigger) -> Void
    let record: () -> Void

    @State private var query = ""

    var body: some View {
        let results = TriggerCatalog.search(query)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search gestures", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = results.first { pick(first.trigger) } }

            List {
                ForEach(TriggerCatalog.Group.allCases, id: \.self) { group in
                    let entries = results.filter { $0.group == group }
                    if !entries.isEmpty {
                        Section(group.title) {
                            ForEach(entries) { entry in
                                Button {
                                    pick(entry.trigger)
                                } label: {
                                    HStack {
                                        Label(entry.title, systemImage: entry.symbol)
                                        Spacer()
                                        if entry.followsFingers {
                                            Text("Follows fingers", comment: "Rules window, trigger list: marks a gesture whose level (volume, brightness) follows the fingers while they move, instead of acting once.")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section("Keyboard") {
                    Button {
                        record()
                    } label: {
                        Label("Record a key combo…", systemImage: "keyboard")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.inset)
        }
        .padding(10)
        .frame(width: 300, height: 380)
    }
}
