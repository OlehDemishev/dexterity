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

            // A drawn shape (#61, ADR-0046): which one, and how it begins. Picked from the list, never recorded.
            if let (shape, way) = trigger?.shapeAndWay {
                ShapeOptions(trigger: $trigger, shape: shape, way: way)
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

/// The options of a drawn shape (ADR-0046): the shape with a picture of it, and how drawing begins: with keys held and
/// one finger, or with 3, 4 or 5 fingers.
private struct ShapeOptions: View {
    @Binding var trigger: Trigger?
    let shape: String
    let way: ShapeWay

    /// How a drawing begins, for the picker: keys held, or this many fingers.
    private enum Start: Hashable { case keys, fingers(Int) }

    /// How the rule begins now; nil for a way no rule can use (a hand-edited file), which the picker then shows as
    /// not chosen, with a tag of its own, until any choice repairs it.
    private var start: Start? {
        guard way.isValid else { return nil }
        return way.fingers == 1 ? .keys : .fingers(way.fingers)
    }

    /// The ready-made shapes, and this rule's own shape if the file names one that does not exist.
    private var choices: [String] {
        ShapeLibrary.readyMadeIDs.contains(shape) ? ShapeLibrary.readyMadeIDs : ShapeLibrary.readyMadeIDs + [shape]
    }

    private func setWay(_ way: ShapeWay) {
        trigger = trigger?.withShapeWay(way)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Picker(selection: Binding(
                    get: { shape },
                    set: { trigger = trigger?.withShape($0) }
                )) {
                    ForEach(choices, id: \.self) { id in
                        Text(verbatim: ShapeLibrary.title(for: id) ?? id).tag(id)
                    }
                } label: {
                    Text("Shape", comment: "Rule editor: the picker under a drawn-shape trigger that chooses which shape (circle, triangle, …) is drawn.")
                }
                ShapePreview(id: shape)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }

            Picker(selection: Binding(
                get: { start },
                set: { picked in
                    switch picked {
                    case nil: break
                    case .keys?: setWay(ShapeWay(fingers: 1, keys: way.keys.isEmpty ? .defaultForShapes : way.keys))
                    case .fingers(let n)?: setWay(ShapeWay(fingers: n))
                    }
                }
            )) {
                if start == nil {
                    Text("Choose how to begin", comment: "Rule editor: shown in the Draw with picker when the rule's way of drawing is none that works (a hand-edited file); any choice fixes it.").tag(Optional<Start>.none)
                }
                Text("One finger, keys held", comment: "Rule editor: a way to begin drawing a shape: hold some modifier keys and draw with one finger.").tag(Optional(Start.keys))
                Text("3 fingers", comment: "Rule editor: a way to begin drawing a shape: draw with three fingers together.").tag(Optional(Start.fingers(3)))
                Text("4 fingers", comment: "Rule editor: a way to begin drawing a shape: draw with four fingers together.").tag(Optional(Start.fingers(4)))
                Text("5 fingers", comment: "Rule editor: a way to begin drawing a shape: draw with five fingers together.").tag(Optional(Start.fingers(5)))
            } label: {
                Text("Draw with", comment: "Rule editor: the picker under a drawn-shape trigger that chooses how drawing begins.")
            }
            .help(Text("Keys: hold them, draw with one finger, let go to run the rule. Fingers: put them down together, draw, lift to run the rule.", comment: "Tooltip of the Draw with picker in the rule editor."))

            if way.fingers == 1 {
                HStack(spacing: 12) {
                    keyToggle(.ctrl, Text("Control key", comment: "Rule editor: a checkbox for a modifier key held while drawing a shape. Use the name of the key on a Mac keyboard in your language."))
                    keyToggle(.opt, Text("Option key", comment: "Rule editor: a checkbox for a modifier key held while drawing a shape. Use the name of the key on a Mac keyboard in your language."))
                    keyToggle(.shift, Text("Shift key", comment: "Rule editor: a checkbox for a modifier key held while drawing a shape. Use the name of the key on a Mac keyboard in your language."))
                    keyToggle(.cmd, Text("Command key", comment: "Rule editor: a checkbox for a modifier key held while drawing a shape. Use the name of the key on a Mac keyboard in your language."))
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    /// A key that goes with the drawing. The last one cannot be turned off: one finger with no keys is only pointing.
    private func keyToggle(_ key: ModifierKeys, _ label: Text) -> some View {
        Toggle(isOn: Binding(
            get: { way.keys.contains(key) },
            set: { on in
                var keys = way.keys
                if on { keys.insert(key) } else { keys.remove(key) }
                if !keys.isEmpty { setWay(ShapeWay(fingers: 1, keys: keys)) }
            }
        )) { label }
        // The last key stays on: one finger with no keys is only pointing.
        .disabled(way.keys == key)
    }
}

/// A shape as it is drawn: the line, and a dot where it begins. System colors, so light and dark both read.
private struct ShapePreview: View {
    let id: String

    var body: some View {
        Canvas { context, size in
            guard let points = ShapeLibrary.template(for: id)?.preview, points.count > 1 else { return }
            let inset = 6.0
            let box = CGSize(width: max(0, size.width - 2 * inset), height: max(0, size.height - 2 * inset))
            func place(_ p: ShapePoint) -> CGPoint {
                CGPoint(x: inset + p.x * box.width, y: inset + (1 - p.y) * box.height)
            }
            var line = Path()
            line.addLines(points.map(place))
            context.stroke(line, with: .color(.primary), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let start = place(points[0])
            context.fill(Path(ellipseIn: CGRect(x: start.x - 3.5, y: start.y - 3.5, width: 7, height: 7)), with: .color(.accentColor))
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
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
