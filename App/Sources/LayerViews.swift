import SwiftUI
import DexterityCore

/// Settings → Keyboard (#107): layers. Every change is the command `saveLayers`.
struct LayerSections: View {
    @ObservedObject var model: LayerModel

    private var settings: LayerSettings { model.settings }

    /// The first key a new layer can sit on: one no other layer has.
    private var nextFreeKey: String? {
        let used = Set(settings.layers.compactMap(\.code))
        return LayerSettings.holderKeys.first { name in LayerSettings.holderCode(for: name).map { !used.contains($0) } ?? false }
    }

    var body: some View {
        Section {
            Menu {
                Button {
                    if let key = nextFreeKey { model.add(nil, on: key) }
                } label: {
                    Text("Layer of Keys", comment: "Settings → Keyboard → Layers: item of the Add Layer menu: a layer where keys turn into other keys.")
                }
                Divider()
                ForEach(MouseLayerPreset.allCases, id: \.self) { preset in
                    Button(preset.title) {
                        if let key = nextFreeKey { model.add(preset, on: key) }
                    }
                }
            } label: {
                Text("Add Layer", comment: "Settings → Keyboard → Layers: button that adds a layer, a key that, held, turns other keys into keys of your choice.")
            }
            .fixedSize()
            .disabled(settings.layers.count >= LayerSettings.maxLayers || nextFreeKey == nil)
            if !settings.layers.isEmpty {
                LabeledContent {
                    Slider(value: Binding(get: { settings.holdTime }, set: { value in model.change { $0.holdTime = value } }),
                           in: LayerSettings.holdTimeRange, step: 0.05)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Layer hold time: \(settings.holdTime, specifier: "%.2f") s", comment: "Settings → Keyboard → Layers: how long a layer key must be held before the layer is on. %.2f is a number of seconds, “s” stands for seconds.")
                }
                Picker(selection: Binding(get: { settings.decision }, set: { value in model.change { $0.decision = value } })) {
                    Text("Another key is pressed and let go", comment: "Settings → Keyboard → Tap-hold keys: a held key becomes its modifiers when another key is pressed and let go while it is held. The safe choice: letters typed in a quick roll stay letters.").tag(TapHoldDecision.onRelease)
                    Text("Another key is pressed", comment: "Settings → Keyboard → Tap-hold keys: a held key becomes its modifiers as soon as another key is pressed while it is held. Faster, but letters typed in a quick roll can turn into shortcuts.").tag(TapHoldDecision.onPress)
                } label: {
                    Text("A held layer key turns the layer on when", comment: "Settings → Keyboard → Layers: picker for when a held layer key turns its layer on before the hold time is up.")
                }
            }
            if settings.usesMouse {
                LabeledContent {
                    Slider(value: Binding(get: { settings.pointerSpeed }, set: { value in model.change { $0.pointerSpeed = value } }),
                           in: MouseKeySpeed.topRange, step: 100)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Pointer top speed: \(Int(settings.pointerSpeed)) points per second", comment: "Settings → Keyboard → Layers: how fast the pointer moves at most when a key moves it. The number is in screen points.")
                }
                LabeledContent {
                    Slider(value: Binding(get: { settings.pointerRamp }, set: { value in model.change { $0.pointerRamp = value } }),
                           in: MouseKeySpeed.rampRange, step: 0.1)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Time to reach top speed: \(settings.pointerRamp, specifier: "%.1f") s", comment: "Settings → Keyboard → Layers: how long a key that moves the pointer is held until the pointer is at its top speed. %.1f is a number of seconds, “s” stands for seconds.")
                }
            }
        } header: {
            Text("Layers", comment: "Settings → Keyboard: heading of the section of layers: while a key is held, other keys turn into other keys (for example H J K L into the arrow keys).")
        } footer: {
            Text("While a layer key is held, the keys below turn into the keys you choose. Tapped alone, the layer key does what you set. A layer key waits a moment before it is typed.", comment: "Settings → Keyboard → Layers: what a layer does, and that its key is typed a moment late.")
        }
        ForEach(settings.layers) { layer in
            LayerSection(model: model, layer: layer)
        }
    }
}

/// One layer: its key, what a tap of it does, its remaps.
private struct LayerSection: View {
    @ObservedObject var model: LayerModel
    let layer: Layer

    private func update(_ edit: @escaping (inout Layer) -> Void) { model.update(layer: layer.key, edit) }

    /// The first pair of keys a new remap gets: one that is not remapped in this layer yet.
    private var nextFreeRemap: LayerRemap? {
        let used = Set(layer.remaps.map(\.from))
        let pairs = [("h", "left"), ("j", "down"), ("k", "up"), ("l", "right"), ("1", "f1"), ("2", "f2"), ("3", "f3"), ("4", "f4"),
                     ("5", "f5"), ("6", "f6"), ("7", "f7"), ("8", "f8"), ("9", "f9"), ("0", "f10")]
        if let pair = pairs.first(where: { !used.contains($0.0) }) { return LayerRemap(from: pair.0, to: pair.1) }
        return LayerSettings.remapKeys.first { !used.contains($0) }.map { LayerRemap(from: $0, to: $0) }
    }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Picker(selection: Binding(
                    get: { layer.key },
                    set: { model.move(layer: layer.key, to: $0) }
                )) {
                    ForEach(LayerSettings.choices(LayerSettings.holderKeys, including: layer.key), id: \.self) { name in
                        if LayerSettings.holderCode(for: name) != nil {
                            Text(KeyCodes.displayName(for: name)).tag(name)
                        } else {
                            Text("Unknown key “\(name)”", comment: "Settings → Keyboard → Tap-hold keys: the picker's entry for a key the settings file names that Dexterity does not know. %@ is the name as the file has it. Use the quotation marks of your language.").tag(name)
                        }
                    }
                } label: {
                    Text("Key", comment: "Settings → Keyboard: picker for which key is the Hyper key or the Super key.")
                }
                .frame(maxWidth: 190)
                // A layer that a tap switches has no tap action of its own.
                if !layer.toggles {
                Picker(selection: Binding(get: { layer.tap }, set: { value in
                    update { $0 = Layer(key: $0.key, tap: value, remaps: $0.remaps, toggles: $0.toggles, offAfter: $0.offAfter) }
                })) {
                    Text("Does nothing", comment: "Settings → Keyboard → Layers: what a layer key does when it is pressed and let go alone: nothing.").tag(LayerTap.nothing)
                    if layer.key != "capslock" {
                        Text("Types the key", comment: "Settings → Keyboard → Layers: what a layer key does when it is pressed and let go alone: it is typed as it is.").tag(LayerTap.itself)
                    }
                    Text("Presses Escape", comment: "Settings → Keyboard → Layers: what a layer key does when it is pressed and let go alone: it presses Escape.").tag(LayerTap.escape)
                } label: {
                    Text("Tapped alone", comment: "Settings → Keyboard → Layers: picker for what a layer key does when it is pressed and let go alone.")
                }
                .frame(maxWidth: 320)
                }
                // With the tap's picker gone the minus button stays at the right.
                if layer.toggles { Spacer(minLength: 0) }
                Button {
                    model.change { $0.layers.removeAll { $0.key == layer.key } }
                } label: {
                    Label {
                        Text("Remove \(KeyCodes.displayName(for: layer.key))", comment: "VoiceOver label of a minus button. The value is an action or app name.")
                    } icon: {
                        Image(systemName: "minus.circle")
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
            ForEach(model.problems(of: layer.key).filter { $0.remapKey == nil }, id: \.self) { problem in
                WarningLabel(problem.message, symbol: "exclamationmark.triangle")
            }
            Toggle(isOn: Binding(get: { layer.toggles }, set: { model.setToggles($0, layer: layer.key) })) {
                Text("A tap also switches the layer on and off", comment: "Settings → Keyboard → Layers: switch of one layer: pressing and letting go of its key turns the layer on until the key is tapped again. Held, the key works as before.")
            }
            if layer.toggles {
                LabeledContent {
                    Slider(value: Binding(get: { layer.offAfter }, set: { value in update { $0.offAfter = value } }),
                           in: Layer.offAfterRange, step: 5)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Switches off after \(Int(layer.offAfter)) s without a key of the layer", comment: "Settings → Keyboard → Layers: a switched-on layer goes off by itself after this many seconds in which none of its keys was pressed. “s” stands for seconds.")
                }
                Text("Escape also switches it off.", comment: "Settings → Keyboard → Layers: under the switch for a layer turned on by a tap.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(layer.remaps) { remap in
                LayerRemapRow(model: model, layerKey: layer.key, remap: remap)
            }
            Button {
                guard let next = nextFreeRemap else { return }
                update { $0.remaps.append(next) }
            } label: {
                Text("Add Remap", comment: "Settings → Keyboard → Layers: button that adds a key that turns into another key while the layer is on.")
            }
            .disabled(layer.remaps.count >= Layer.maxRemaps || nextFreeRemap == nil)
        } header: {
            Text("Layer on \(KeyCodes.displayName(for: layer.key))", comment: "Settings → Keyboard → Layers: heading of one layer. %@ is the key that holds it, as a menu shows it (a letter, ⇪, Space).")
        }
    }
}

/// One remap of a layer: the key, the key it becomes, and the modifiers it is pressed with.
private struct LayerRemapRow: View {
    @ObservedObject var model: LayerModel
    let layerKey: String
    let remap: LayerRemap

    private func modifierName(_ modifier: KeyModifier) -> String {
        switch modifier {
        case .ctrl: return String(localized: "Control", comment: "The Control modifier key, as macOS names it.")
        case .opt: return String(localized: "Option", comment: "The Option modifier key, as macOS names it.")
        case .shift: return String(localized: "Shift", comment: "The Shift modifier key, as macOS names it.")
        case .cmd: return String(localized: "Command", comment: "The Command modifier key, as macOS names it.")
        }
    }

    private func update(_ edit: @escaping (inout LayerRemap) -> Void) {
        model.change { settings in
            guard let layer = settings.layers.firstIndex(where: { $0.key == layerKey }),
                  let index = settings.layers[layer].remaps.firstIndex(where: { $0.from == remap.from }) else { return }
            edit(&settings.layers[layer].remaps[index])
        }
    }

    /// The mouse actions, in a group of their own.
    @ViewBuilder private var mouseChoices: some View {
        Section {
            ForEach(MouseKeyTarget.allCases, id: \.self) { target in Text(target.title).tag(target.rawValue) }
        } header: {
            Text("Mouse", comment: "Settings → Keyboard → Layers: heading in the menu of what a key becomes, above the mouse actions (move the pointer, scroll, click).")
        }
    }

    @ViewBuilder private func keyChoices(_ current: String) -> some View {
        ForEach(LayerSettings.choices(LayerSettings.remapKeys, including: current), id: \.self) { name in
            if LayerSettings.remapCode(for: name) != nil {
                Text(LayerSettings.displayName(for: name)).tag(name)
            } else {
                Text("Unknown key “\(name)”", comment: "Settings → Keyboard → Tap-hold keys: the picker's entry for a key the settings file names that Dexterity does not know. %@ is the name as the file has it. Use the quotation marks of your language.").tag(name)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Picker(selection: Binding(
                    get: { remap.from },
                    set: { name in
                        // A key that is already remapped in this layer is not taken twice (compared by code).
                        let code = LayerSettings.remapCode(for: name)
                        let others = model.settings.layers.first { $0.key == layerKey }?.remaps ?? []
                        guard !others.contains(where: { $0.from != remap.from && LayerSettings.remapCode(for: $0.from) == code }) else { return }
                        update { $0.from = name }
                    }
                )) {
                    keyChoices(remap.from)
                } label: {
                    Text("Key to remap", comment: "Settings → Keyboard → Layers: picker for the key that turns into another key while the layer is on.")
                }
                .labelsHidden()
                // The names of the number pad's keys are long.
                .frame(maxWidth: LayerSettings.keypadKeys.contains(remap.from.lowercased()) ? 230 : 130)
                Image(systemName: "arrow.right").accessibilityHidden(true)
                Picker(selection: Binding(get: { remap.mouseTarget?.rawValue ?? remap.to },
                                          set: { model.setTarget($0, of: remap.from, in: layerKey) })) {
                    if remap.mouseTarget == nil {
                        keyChoices(remap.to)
                    } else {
                        ForEach(LayerSettings.remapKeys, id: \.self) { name in Text(LayerSettings.displayName(for: name)).tag(name) }
                    }
                    mouseChoices
                } label: {
                    Text("Becomes", comment: "Settings → Keyboard → Layers: picker for the key that a remapped key turns into while the layer is on.")
                }
                .labelsHidden()
                .frame(maxWidth: remap.mouseTarget != nil ? 290 : LayerSettings.keypadKeys.contains(remap.to.lowercased()) ? 230 : 130)
                // A mouse action takes no modifiers; a file that gives it some still shows them, to be taken off.
                if remap.mouseTarget == nil || !remap.modifiers.isEmpty {
                HStack(spacing: 8) {
                    ForEach(KeyModifier.allCases, id: \.self) { modifier in
                        Toggle(isOn: Binding(
                            get: { remap.modifiers.contains(ModifierKeys(modifier)) },
                            set: { on in update { if on { $0.modifiers.insert(ModifierKeys(modifier)) } else { $0.modifiers.remove(ModifierKeys(modifier)) } } }
                        )) {
                            Text(modifier.symbol)
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(modifierName(modifier))
                    }
                }
                }
                Button {
                    model.change { settings in
                        guard let layer = settings.layers.firstIndex(where: { $0.key == layerKey }) else { return }
                        settings.layers[layer].remaps.removeAll { $0.from == remap.from }
                    }
                } label: {
                    Label {
                        Text("Remove \(LayerSettings.displayName(for: remap.from))", comment: "VoiceOver label of a minus button. The value is an action or app name.")
                    } icon: {
                        Image(systemName: "minus.circle")
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
            ForEach(model.problems(of: layerKey).filter { $0.remapKey?.lowercased() == remap.from.lowercased() }, id: \.self) { problem in
                WarningLabel(problem.message, symbol: "exclamationmark.triangle")
            }
        }
    }
}
