import SwiftUI
import DexterityCore

/// Settings → Keyboard (#106): tap-hold keys and the times of double presses and keys together. Every change is the command
/// `saveKeyPresses`.
struct KeyPressSections: View {
    @ObservedObject var model: KeyPressModel

    private var settings: KeyPressSettings { model.settings }

    var body: some View {
        tapHoldSection
        timingSection
        modifierTapSection
        sequenceSection
    }

    // MARK: - A modifier pressed alone (#110)

    private var modifierTapSection: some View {
        Section {
            LabeledContent {
                Slider(value: Binding(get: { settings.modifierTapLimit }, set: { value in model.change { $0.modifierTapLimit = value } }),
                       in: KeyPressSettings.modifierTapLimitRange, step: 0.05)
                    .frame(maxWidth: 220)
            } label: {
                Text("Longest press: \(settings.modifierTapLimit, specifier: "%.2f") s", comment: "Settings → Keyboard → A modifier pressed alone: how long the modifier key may be held and still count. %.2f is a number of seconds, “s” stands for seconds.")
            }
        } header: {
            Text("A modifier pressed alone", comment: "Settings → Keyboard: heading of the section about rules that start with Command, Option, Control or Shift pressed and let go on its own.")
        } footer: {
            Text("For rules whose trigger is Command, Option, Control or Shift pressed alone. The key works as usual; a longer press, another key, a click or a scroll in between does not count.", comment: "Settings → Keyboard → A modifier pressed alone: what the time is for and what cancels the rule.")
        }
    }

    // MARK: - Leader sequences (#107)

    private var sequenceSection: some View {
        Section {
            LabeledContent {
                Slider(value: Binding(get: { settings.sequenceTimeout }, set: { value in model.change { $0.sequenceTimeout = value } }),
                       in: SequenceLimits.timeoutRange, step: 0.25)
                    .frame(maxWidth: 220)
            } label: {
                Text("Time for each key: \(settings.sequenceTimeout, specifier: "%.2f") s", comment: "Settings → Keyboard → Leader sequences: how long each key of a sequence may take after the one before. %.2f is a number of seconds, “s” stands for seconds.")
            }
            ForEach(Array(model.sequenceProblems.enumerated()), id: \.offset) { _, problem in
                Label(problem.message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Leader sequences", comment: "Settings → Keyboard: heading of the section about rules that start with a leader key followed by other keys.")
        } footer: {
            Text("For rules whose trigger is a leader key followed by other keys. After the leader, the next keys are not typed: a small panel lists what can follow, and each key must come within this time of the one before. Escape, a key that is in no sequence, or the time running out leaves it and types nothing.", comment: "Settings → Keyboard → Leader sequences: what the time is for, what the panel shows, and how the mode ends.")
        }
    }

    // MARK: - Tap-hold

    private var tapHoldSection: some View {
        Section {
            ForEach(settings.tapHold) { entry in
                TapHoldRow(model: model, entry: entry)
            }
            Button {
                guard let key = settings.nextFreeTapHoldKey() else { return }
                model.change { $0.tapHold.append(TapHoldKey(key: key, modifiers: [.ctrl])) }
            } label: {
                Text("Add Tap-Hold Key", comment: "Settings → Keyboard → Tap-hold keys: button that adds a key that types itself when tapped and acts as modifiers when held.")
            }
            .disabled(settings.tapHold.count >= KeyPressSettings.maxKeys || settings.nextFreeTapHoldKey() == nil)
            if !settings.tapHold.isEmpty {
                LabeledContent {
                    Slider(value: Binding(get: { settings.holdTime }, set: { value in model.change { $0.holdTime = value } }),
                           in: KeyPressSettings.holdTimeRange, step: 0.05)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Hold time: \(settings.holdTime, specifier: "%.2f") s", comment: "Settings → Keyboard → Tap-hold keys: how long a key must be held before it acts as its modifiers. %.2f is a number of seconds, “s” stands for seconds.")
                }
                Picker(selection: Binding(get: { settings.decision }, set: { value in model.change { $0.decision = value } })) {
                    Text("Another key is pressed and let go", comment: "Settings → Keyboard → Tap-hold keys: a held key becomes its modifiers when another key is pressed and let go while it is held. The safe choice: letters typed in a quick roll stay letters.").tag(TapHoldDecision.onRelease)
                    Text("Another key is pressed", comment: "Settings → Keyboard → Tap-hold keys: a held key becomes its modifiers as soon as another key is pressed while it is held. Faster, but letters typed in a quick roll can turn into shortcuts.").tag(TapHoldDecision.onPress)
                } label: {
                    Text("A held key becomes a modifier when", comment: "Settings → Keyboard → Tap-hold keys: picker for when a held key is taken for its modifiers before the hold time is up.")
                }
            }
        } header: {
            Text("Tap-hold keys", comment: "Settings → Keyboard: heading of the section of keys that type themselves when tapped and act as modifiers when held (home row mods).")
        } footer: {
            Text("A tap types the key. Held with another key, or for the hold time, it acts as the modifiers you choose. A tap-hold key waits a moment before it is typed.", comment: "Settings → Keyboard → Tap-hold keys: what tap-hold does, and that the key is typed a moment late.")
        }
    }

    // MARK: - Timing

    private var timingSection: some View {
        Section {
            LabeledContent {
                Slider(value: Binding(get: { settings.chordWindow }, set: { value in model.change { $0.chordWindow = value } }),
                       in: KeyPressSettings.chordWindowRange, step: 0.01)
                    .frame(maxWidth: 220)
            } label: {
                Text("Keys together: \(settings.chordWindow, specifier: "%.2f") s", comment: "Settings → Keyboard: how close in time two keys must be pressed to count as pressed together. %.2f is a number of seconds, “s” stands for seconds.")
            }
            LabeledContent {
                Slider(value: Binding(get: { settings.doublePressWindow }, set: { value in model.change { $0.doublePressWindow = value } }),
                       in: KeyPressSettings.doublePressWindowRange, step: 0.05)
                    .frame(maxWidth: 220)
            } label: {
                Text("Double press: \(settings.doublePressWindow, specifier: "%.2f") s", comment: "Settings → Keyboard: how soon the second press of a key must follow the first to count as a double press. %.2f is a number of seconds, “s” stands for seconds.")
            }
        } header: {
            Text("Double presses and keys together", comment: "Settings → Keyboard: heading of the section with the times for rules that start with a key pressed twice, or two keys pressed together.")
        } footer: {
            Text("For rules whose trigger is a double press of a key, or two keys pressed together. A key that has such a rule waits this long before it is typed.", comment: "Settings → Keyboard: what the times are for, and that a key with such a rule is typed a moment late.")
        }
    }
}

/// One tap-hold key: which key, which modifiers it acts as, its own hold time (or the default).
private struct TapHoldRow: View {
    @ObservedObject var model: KeyPressModel
    let entry: TapHoldKey

    /// The own hold times to choose from, besides the default.
    private static let times: [Double] = [0.15, 0.2, 0.25, 0.3, 0.4, 0.5]

    private func modifierName(_ modifier: KeyModifier) -> String {
        switch modifier {
        case .ctrl: return String(localized: "Control", comment: "The Control modifier key, as macOS names it.")
        case .opt: return String(localized: "Option", comment: "The Option modifier key, as macOS names it.")
        case .shift: return String(localized: "Shift", comment: "The Shift modifier key, as macOS names it.")
        case .cmd: return String(localized: "Command", comment: "The Command modifier key, as macOS names it.")
        }
    }

    private func update(_ edit: @escaping (inout TapHoldKey) -> Void) {
        model.change { settings in
            guard let index = settings.tapHold.firstIndex(where: { $0.key == entry.key }) else { return }
            edit(&settings.tapHold[index])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Picker(selection: Binding(
                    get: { entry.key },
                    set: { name in
                        // A key that already has an entry is not taken twice (compared by code, so an alias counts).
                        let code = KeyCodes.code(for: name)
                        guard !model.settings.tapHold.contains(where: { $0.key != entry.key && KeyCodes.code(for: $0.key) == code }) else { return }
                        update { $0.key = name }
                    }
                )) {
                    ForEach(KeyPressSettings.tapHoldKeyChoices(including: entry.key), id: \.self) { name in
                        if KeyPressSettings.isKnownKey(name) {
                            Text(KeyCodes.displayName(for: name)).tag(name)
                        } else {
                            Text("Unknown key “\(name)”", comment: "Settings → Keyboard → Tap-hold keys: the picker's entry for a key the settings file names that Dexterity does not know. %@ is the name as the file has it. Use the quotation marks of your language.").tag(name)
                        }
                    }
                } label: {
                    Text("Key", comment: "Settings → Keyboard: picker for which key is the Hyper key or the Super key.")
                }
                .frame(maxWidth: 190)
                HStack(spacing: 8) {
                    ForEach(KeyModifier.allCases, id: \.self) { modifier in
                        Toggle(isOn: Binding(
                            get: { entry.modifiers.contains(ModifierKeys(modifier)) },
                            set: { on in update { if on { $0.modifiers.insert(ModifierKeys(modifier)) } else { $0.modifiers.remove(ModifierKeys(modifier)) } } }
                        )) {
                            Text(modifier.symbol)
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(modifierName(modifier))
                    }
                }
                Picker(selection: Binding(
                    get: { entry.holdTime.map { Self.nearest($0) } },
                    set: { value in update { $0.holdTime = value } }
                )) {
                    Text("Default time", comment: "Settings → Keyboard → Tap-hold keys: the key uses the hold time set for all tap-hold keys.").tag(Double?.none)
                    ForEach(Self.times, id: \.self) { time in
                        Text("\(time, specifier: "%.2f") s", comment: "A number of seconds, “s” stands for seconds.").tag(Double?.some(time))
                    }
                } label: {
                    Text("Hold time", comment: "Settings → Keyboard → Tap-hold keys: picker for the hold time of one key.")
                }
                .labelsHidden()
                .frame(maxWidth: 120)
                Button {
                    model.change { $0.tapHold.removeAll { $0.key == entry.key } }
                } label: {
                    Label {
                        Text("Remove \(KeyCodes.displayName(for: entry.key))", comment: "VoiceOver label of a minus button. The value is an action or app name.")
                    } icon: {
                        Image(systemName: "minus.circle")
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
            ForEach(model.problems(of: entry.key), id: \.self) { problem in
                Label(problem.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }

    /// The listed time that is closest to a time read from a file, so the picker always shows a choice.
    private static func nearest(_ time: Double) -> Double {
        times.min { abs($0 - time) < abs($1 - time) } ?? 0.2
    }
}
