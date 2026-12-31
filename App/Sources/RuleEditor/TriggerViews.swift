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
            // Record goes to the next line where both do not fit.
            ChipsLayout(spacing: 8) {
                Button {
                    showPicker = true
                } label: {
                    Group {
                        if let trigger {
                            Label(trigger.title(shapes: editor.shapes), systemImage: TriggerCatalog.symbol(for: trigger))
                        } else {
                            Label("Choose Trigger…", systemImage: "hand.tap")
                        }
                    }
                    // A long trigger is read whole, on two lines.
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                }
                .buttonStyle(LookButtonStyle(kind: .field))
                .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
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
                .help("Pick a trigger from the list")

                if !editor.isRecording(target) {
                    Button {
                        editor.startRecording(target)
                    } label: {
                        Label("Record", systemImage: "record.circle")
                    }
                    .buttonStyle(LookButtonStyle())
                    .fixedSize()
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

            // An abbreviation that is typed (#109, ADR-0054): the text and its two options. Typed here, never recorded.
            if let typed = trigger, let parts = typed.typedParts {
                TypedOptions(trigger: $trigger, typed: typed, parts: parts)
            }

            // A mouse button (ADR-0067): which one, what it does, with which keys. Picked, never recorded.
            if case .mouseButton(let button, let press, let modifiers)? = trigger {
                MouseButtonOptions(trigger: $trigger, button: button, press: press, modifiers: modifiers ?? [])
            }

            if case .systemEvent(let kind, let app)? = trigger {
                SystemEventOptions(trigger: $trigger, kind: kind, app: app)
            }

            if case .screenEdge(let place, let action)? = trigger {
                ScreenEdgeOptions(trigger: $trigger, place: place, action: action)
            }

            // A key pressed twice, or two keys pressed together (#106, ADR-0051): which keys. Picked from the list, never recorded.
            if let keys = trigger, keys.isKeyPress {
                KeyPressOptions(trigger: $trigger, keys: keys)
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
    @EnvironmentObject var editor: RuleEditorModel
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

    /// The ready-made shapes, then the user's own, and this rule's shape if it is none of them (deleted, or not in the file).
    private var choices: [String] {
        let known = editor.shapes.ids
        return known.contains(shape) ? known : known + [shape]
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
                        Text(verbatim: editor.shapes.displayName(for: id)).tag(id)
                    }
                } label: {
                    Text("Shape", comment: "Rule editor: the picker under a drawn-shape trigger that chooses which shape (circle, triangle, …) is drawn.")
                }
                ShapeDrawing(points: editor.shapes.template(for: shape)?.preview ?? [])
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }

            OwnShapeTools(current: shape) { id in trigger = trigger?.withShape(id) }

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
                ChipsLayout(spacing: 12) {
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

/// The abbreviation of a "typing" trigger (#109, ADR-0054) and its two options.
private struct TypedOptions: View {
    @Binding var trigger: Trigger?
    let typed: Trigger
    let parts: Trigger.TypedParts

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(text: Binding(get: { parts.text }, set: { trigger = typed.withTyped(text: $0) })) {
                Text("Abbreviation", comment: "Rule editor: the field under the trigger “typing an abbreviation” that holds the short text the user types to run the rule.")
            }
            .frame(maxWidth: 260)
            .autocorrectionDisabled()
            Toggle(isOn: Binding(get: { parts.wordStart }, set: { trigger = typed.withTyped(wordStart: $0) })) {
                Text("Only at the start of a word", comment: "Rule editor: a checkbox of a typed abbreviation; on, it does not count in the middle of a word.")
            }
            Toggle(isOn: Binding(get: { parts.exactCase }, set: { trigger = typed.withTyped(exactCase: $0) })) {
                Text("Exact capital and small letters", comment: "Rule editor: a checkbox of a typed abbreviation; on, “Ab” and “ab” are different.")
            }
            Text("When you finish typing it, the abbreviation is deleted and the rule runs. It does not work in password fields or with input methods.", comment: "Rule editor: note under a typed abbreviation. Use the macOS term for input method.")
                .font(Look.noteFont).foregroundStyle(.secondary)
        }
    }
}

/// The keys of a double press, or of two keys pressed together (#106). A key that has such a rule waits a moment before it is
/// typed, which the note under it says.
private struct KeyPressOptions: View {
    @Binding var trigger: Trigger?
    let keys: Trigger
    /// The trigger as it is now (the pickers change one part of it).
    private var keys0: Trigger { keys }

    private func keyName(_ name: String) -> String {
        switch PressedKey.modifier(named: name) {
        case .cmd?: return String(localized: "Command", comment: "The Command modifier key, as macOS names it.")
        case .shift?: return String(localized: "Shift", comment: "The Shift modifier key, as macOS names it.")
        case .opt?: return String(localized: "Option", comment: "The Option modifier key, as macOS names it.")
        case .ctrl?: return String(localized: "Control", comment: "The Control modifier key, as macOS names it.")
        case nil: return KeyCodes.displayName(for: name)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch keys.canonical {
            case .modifierTap(let key):
                Picker(selection: Binding(get: { key }, set: { trigger = keys.withModifierTapKey($0) })) {
                    ForEach(ModifierTapKey.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Key", comment: "Keyboard section: picker for which key is the Hyper key or the Super key.")
                }
                Text("The key works as usual. The rule runs when it is pressed and let go quickly, with no other key, click or scroll in between.", comment: "Rule editor: note under a trigger of a modifier key pressed alone.")
                    .font(Look.noteFont).foregroundStyle(.secondary)
            case .keyDoublePress(let key):
                Picker(selection: Binding(get: { key }, set: { trigger = keys.withDoublePressKey($0) })) {
                    ForEach(Trigger.doublePressChoices(including: key), id: \.self) { name in
                        Text(keyName(name)).tag(name)
                    }
                } label: {
                    Text("Key", comment: "Keyboard section: picker for which key is the Hyper key or the Super key.")
                }
                if PressedKey.modifier(named: key) == nil {
                    Text("The key waits a moment before it is typed, to see if a second press follows. A modifier key never waits.", comment: "Rule editor: note under a double press of an ordinary key.")
                        .font(Look.noteFont).foregroundStyle(.secondary)
                }
            case .keyChord(let chord) where chord.count == 2:
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { index in
                        Picker(selection: Binding(get: { chord[index] }, set: { trigger = keys.withChordKey(at: index, $0) })) {
                            ForEach(Trigger.chordChoices(including: chord[index]), id: \.self) { name in
                                Text(keyName(name)).tag(name)
                            }
                        } label: {
                            index == 0
                                ? Text("First key", comment: "Rule editor: picker for the first of the two keys that are pressed together.")
                                : Text("Second key", comment: "Rule editor: picker for the second of the two keys that are pressed together.")
                        }
                    }
                }
                Text("Both keys go down within a moment of each other. Typed one after the other, they stay letters. Each key waits a moment before it is typed.", comment: "Rule editor: note under a trigger of two keys pressed together.")
                    .font(Look.noteFont).foregroundStyle(.secondary)
            case .keySequence(let leader, let keys):
                sequence(leader: leader, keys: keys)
            default:
                EmptyView()
            }
        }
    }

    /// A leader sequence (#107, ADR-0052): the leader key with its modifiers (Hyper is all four, one button), then one to four keys,
    /// each picked from a list. Never recorded: the keys are the user's own, picked here.
    @ViewBuilder
    private func sequence(leader: KeyCombo, keys: [String]) -> some View {
        let modifiers = ModifierKeys(leader.modifiers)
        ChipsLayout(spacing: 12) {
            Picker(selection: Binding(get: { leader.key }, set: { trigger = keys0.withSequenceLeader(key: $0, modifiers: modifiers) })) {
                ForEach(Trigger.sequenceLeaderChoices(including: leader.key), id: \.self) { name in
                    Text(keyName(name)).tag(name)
                }
            } label: {
                Text("Leader key", comment: "Rule editor: picker for the key that begins a leader sequence (a key, then other keys, run a rule).")
            }
            .frame(maxWidth: 220)
            ForEach(KeyModifier.allCases, id: \.self) { modifier in
                Toggle(isOn: Binding(
                    get: { modifiers.contains(ModifierKeys(modifier)) },
                    set: { on in
                        var next = modifiers
                        if on { next.insert(ModifierKeys(modifier)) } else { next.remove(ModifierKeys(modifier)) }
                        trigger = keys0.withSequenceLeader(key: leader.key, modifiers: next)
                    }
                )) {
                    Text(modifier.symbol)
                }
                .toggleStyle(.checkbox)
                .accessibilityLabel(keyName(PressedKey.name(of: modifier)))
            }
            Button {
                trigger = keys0.withSequenceLeader(key: leader.key, modifiers: [.ctrl, .opt, .shift, .cmd])
            } label: {
                Text("Hyper (⌃⌥⇧⌘)", comment: "Rule editor: button that sets the leader's modifiers to all four, which is what the Hyper key stands for. The symbols are not translated.")
            }
        }
        ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
            HStack(spacing: 12) {
                Picker(selection: Binding(get: { key }, set: { trigger = keys0.withSequenceKey(at: index, $0) })) {
                    ForEach(Trigger.sequenceKeyChoices(including: key), id: \.self) { name in
                        Text(keyName(name)).tag(name)
                    }
                } label: {
                    Text("Key \(index + 1)", comment: "Rule editor: picker for one of the keys that follow the leader of a sequence. The number is its place (1 to 4).")
                }
                .frame(maxWidth: 220)
                if keys.count > 1 {
                    Button {
                        trigger = keys0.removingSequenceKey(at: index)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Remove Key \(index + 1)", comment: "Rule editor: VoiceOver label of the button that takes a key out of a leader sequence. The number is its place."))
                }
            }
        }
        if keys.count < SequenceLimits.maxKeys {
            Button {
                trigger = keys0.addingSequenceKey(Trigger.sequenceKeyChoices.first { name in !keys.contains(name) } ?? "a")
            } label: {
                Text("Add Key", comment: "Rule editor: button that adds one more key after the leader of a sequence.")
            }
        }
        Text("After the leader, the next keys are not typed: a small panel lists what can follow. Escape, a key that is in no sequence, or the time set in Keyboard → Timing and Layers running out leaves it and types nothing. The leader itself is no longer typed where this rule works.", comment: "Rule editor: note under a leader sequence trigger. Keyboard → Timing and Layers is the section Keyboard of the main window and its page.")
            .font(Look.noteFont).foregroundStyle(.secondary)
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
                        .font(Look.noteFont)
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
        .lookCard(fill: Look.accentFill.opacity(0.12), line: Look.accentFill.opacity(0.4), radius: 9)
    }
}

/// The searchable trigger list. Return picks the first match.
struct TriggerPicker: View {
    let pick: (Trigger) -> Void
    let record: () -> Void

    @State private var query = ""

    var body: some View {
        let results = TriggerCatalog.search(query)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search triggers", text: $query)
                .textFieldStyle(.roundedBorder)
                // A title that says the words wins over one that only has them among its search words.
                .onSubmit {
                    if let first = results.first(where: { $0.title.localizedStandardContains(query) }) ?? results.first {
                        pick(first.trigger)
                    }
                }

            List {
                // One Keyboard section, first (#149): recording a key combo, then the triggers of the keyboard.
                Section("Keyboard") {
                    Button {
                        record()
                    } label: {
                        Label("Record a key combo…", systemImage: "keyboard")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    rows(results.filter { $0.group == .keyboard })
                }
                ForEach(TriggerCatalog.Group.allCases.filter { $0 != .keyboard }, id: \.self) { group in
                    let entries = results.filter { $0.group == group }
                    if !entries.isEmpty {
                        Section(group.title) { rows(entries) }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(10)
        .frame(width: 300, height: 380)
    }

    private func rows(_ entries: [TriggerCatalog.Entry]) -> some View {
        ForEach(entries) { entry in
            Button {
                pick(entry.trigger)
            } label: {
                HStack {
                    Label(entry.title, systemImage: entry.symbol)
                    Spacer()
                    if entry.followsFingers {
                        Text("Follows fingers", comment: "Rules window, trigger list: marks a gesture whose level (volume, brightness) follows the fingers while they move, instead of acting once.")
                            .font(Look.noteFont)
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

/// Which mouse button starts the rule, how, and with which keys held (ADR-0067).
private struct MouseButtonOptions: View {
    @Binding var trigger: Trigger?
    let button: Int
    let press: MousePress
    let modifiers: ModifierKeys

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(selection: Binding(get: { button }, set: { set($0, press, modifiers) })) {
                ForEach(Array(2...7) + (button > 7 ? [button] : []), id: \.self) { number in
                    // Counted from 1, as people do.
                    Text(verbatim: "\(number + 1)").tag(number)
                }
            } label: {
                Text("Button", comment: "Rule editor: picker of the number of a mouse button.")
            }
            Picker(selection: Binding(get: { press }, set: { set(button, $0, modifiers) })) {
                Text("Click").tag(MousePress.click)
                Text("Double click", comment: "Rule editor: what a mouse button does. A noun.").tag(MousePress.doubleClick)
                Text("Hold").tag(MousePress.hold)
                Text("Hold and move up", comment: "Rule editor: what a mouse button does.").tag(MousePress.up)
                Text("Hold and move down", comment: "Rule editor: what a mouse button does.").tag(MousePress.down)
                Text("Hold and move left", comment: "Rule editor: what a mouse button does.").tag(MousePress.left)
                Text("Hold and move right", comment: "Rule editor: what a mouse button does.").tag(MousePress.right)
            } label: {
                Text("Gesture", comment: "Rule editor: picker of what a mouse button does (click, hold, move).")
            }
            HStack(spacing: 12) {
                ForEach(KeyModifier.allCases.sorted(), id: \.self) { key in
                    Toggle(key.symbol, isOn: Binding(
                        get: { modifiers.modifiers.contains(key) },
                        set: { on in
                            var keys = Set(modifiers.modifiers)
                            if on { keys.insert(key) } else { keys.remove(key) }
                            set(button, press, ModifierKeys(Array(keys)))
                        }))
                }
            }
            Text("Button 3 is the wheel; 4 and 5 are usually Back and Forward. The Mouse feature must be on.",
                 comment: "Rule editor: note under a trigger of a mouse button. Back and Forward: the usual names of a mouse's side buttons.")
                .lookNote()
        }
    }

    private func set(_ button: Int, _ press: MousePress, _ modifiers: ModifierKeys) {
        trigger = .mouseButton(button: button, press: press, modifiers: modifiers.isEmpty ? nil : modifiers)
    }
}

/// What on the Mac starts the rule, and for an app which one (ADR-0070).
private struct SystemEventOptions: View {
    @Binding var trigger: Trigger?
    let kind: SystemEventKind
    let app: String?
    @State private var showPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(selection: Binding(get: { kind }, set: choose)) {
                Text("An app opens", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.appOpened)
                Text("An app quits", comment: "Rule editor: what on the Mac starts a rule. Use macOS's own word for Quit.").tag(SystemEventKind.appQuit)
                Text("Power adapter connected", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.powerConnected)
                Text("Power adapter disconnected", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.powerDisconnected)
                Text("The Mac wakes", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.wake)
                Text("A time of day", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.time)
                Text("A USB device connects", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.usbConnected)
                Text("A USB device disconnects", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.usbDisconnected)
                Text("A Bluetooth device connects", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.bluetoothConnected)
                Text("A Bluetooth device disconnects", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.bluetoothDisconnected)
                Text("The Mac joins a Wi-Fi network", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.wifiJoined)
                Text("The Mac leaves a Wi-Fi network", comment: "Rule editor: what on the Mac starts a rule.").tag(SystemEventKind.wifiLeft)
                Text("The clipboard changes", comment: "Rule editor: what on the Mac starts a rule. Use macOS's word for the clipboard.").tag(SystemEventKind.clipboardChanged)
            } label: {
                Text("When", comment: "Rule editor: picker of what on the Mac starts the rule.")
            }
            if kind.needsApp {
                HStack {
                    if let app, !app.isEmpty { AppLabel(bundleID: app) }
                    Button("Choose App…") { showPicker = true }
                        .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
                            AppPicker(excluding: []) { bundleID in
                                trigger = .systemEvent(kind: kind, app: bundleID)
                                showPicker = false
                            }
                        }
                }
            }
            detail
            Text("Runs by itself while Dexterity is running. The apps chosen for the rule still count: they are about the app in front.",
                 comment: "Rule editor: note under a trigger that happens on the Mac.")
                .lookNote()
        }
    }

    /// Another kind keeps the value only where it means the same thing.
    private func choose(_ new: SystemEventKind) {
        let same = new.needsApp && kind.needsApp || Self.name(of: new) != nil && Self.name(of: new) == Self.name(of: kind)
        trigger = .systemEvent(kind: new, app: new == .time ? "09:00" : same ? app : nil)
    }

    private static func name(of kind: SystemEventKind) -> Int? {
        switch kind {
        case .usbConnected, .usbDisconnected: return 1
        case .bluetoothConnected, .bluetoothDisconnected: return 2
        case .wifiJoined, .wifiLeft: return 3
        default: return nil
        }
    }

    @ViewBuilder private var detail: some View {
        if kind == .time {
            DatePicker(selection: Binding(get: {
                let time = app.flatMap(ScheduledTime.init) ?? ScheduledTime(hour: 9, minute: 0)
                return Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
            }, set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                trigger = .systemEvent(kind: kind, app: ScheduledTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0).text)
            }), displayedComponents: .hourAndMinute) {
                Text("Time", comment: "Rule editor: the time of day a rule starts at.")
            }
        } else if Self.name(of: kind) != nil {
            TextField(text: Binding(get: { app ?? "" }, set: { trigger = .systemEvent(kind: kind, app: $0.isEmpty ? nil : $0) })) {
                Text("Name", comment: "Rule editor: field for the name of a device or a Wi-Fi network.")
            }
            if Self.name(of: kind) == 3 {
                Text("Write the network's name exactly. macOS asks for access to your location, without which it does not tell the name.",
                     comment: "Rule editor: note under the Wi-Fi network's name.")
                    .lookNote()
            } else {
                Text("Write the device's name exactly as macOS shows it.", comment: "Rule editor: note under a device's name.")
                    .lookNote()
            }
        }
    }
}

/// Which corner or edge starts the rule, and what the pointer does there (ADR-0067).
private struct ScreenEdgeOptions: View {
    @Binding var trigger: Trigger?
    let place: ScreenPlace
    let action: ScreenPlaceAction

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(selection: Binding(get: { place }, set: { trigger = .screenEdge(place: $0, action: action) })) {
                ForEach(ScreenPlace.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("Where", comment: "Rule editor: picker of a corner or edge of the screen.")
            }
            Picker(selection: Binding(get: { action }, set: { trigger = .screenEdge(place: place, action: $0) })) {
                Text("The pointer rests there", comment: "Rule editor: what starts a rule at a corner of the screen.").tag(ScreenPlaceAction.rest)
                Text("The wheel turns up there", comment: "Rule editor: what starts a rule at a corner of the screen.").tag(ScreenPlaceAction.wheelUp)
                Text("The wheel turns down there", comment: "Rule editor: what starts a rule at a corner of the screen.").tag(ScreenPlaceAction.wheelDown)
            } label: {
                Text("Gesture", comment: "Rule editor: picker of what a mouse button does (click, hold, move).")
            }
            Text("macOS’s own hot corners still act as well. The Mouse feature must be on.",
                 comment: "Rule editor: note under a trigger of a screen corner. “hot corners”: macOS's name for them.")
                .lookNote()
        }
    }
}
