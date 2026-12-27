import SwiftUI
import DexterityCore

/// Settings → Keyboard (#105, #106, #107): the Hyper key and the Super key (`saveHyperSuper`), tap-hold keys and key timing
/// (`saveKeyPresses`), layers (`saveLayers`).
struct KeyboardTab: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var apps = InstalledApps()

    var body: some View {
        HyperSuperForm(model: model.hyperSuper, keyPresses: model.keyPresses, layers: model.layers, layouts: model.layoutSettings,
                       quitProtection: model.quitProtection, cleaning: model.cleaning)
            .environmentObject(apps)
            .onAppear {
                model.hyperSuper.open()
                model.keyPresses.open()
                model.layers.open()
                model.quitProtection.open()
                model.cleaning.open()
                model.layoutSettings.load()
                apps.scan(extraBundleIDs: model.hyperSuper.settings.super.ordinaryApps + model.layoutSettings.settings.apps.map(\.app)
                    + model.quitProtection.settings.apps)
            }
            // Layouts may have been switched on or off in System Settings meanwhile.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.layoutSettings.load()
            }
    }
}

struct HyperSuperForm: View {
    @ObservedObject var model: HyperSuperModel
    @ObservedObject var keyPresses: KeyPressModel
    @ObservedObject var layers: LayerModel
    @ObservedObject var layouts: LayoutSettingsModel
    @ObservedObject var quitProtection: QuitProtectionModel
    @ObservedObject var cleaning: CleaningModel
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var apps: InstalledApps
    @State private var showPicker = false

    private var hyper: HyperSettings { model.settings.hyper }
    private var superKey: SuperSettings { model.settings.super }

    var body: some View {
        Form {
            hyperSection
            superSection
            KeyPressSections(model: keyPresses)
            LayerSections(model: layers)
            LayoutSettingsSections(model: layouts)
            QuitProtectionSections(model: quitProtection)
            CleaningSections(model: cleaning)
            if let text = app.status.keyRemapProblem, hyper.enabled || superKey.enabled || layers.settings.layers.contains(where: { $0.key == "capslock" }) {
                Section {
                    WarningLabel(text, symbol: "exclamationmark.triangle")
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Hyper

    private var hyperSection: some View {
        Section {
            Toggle(isOn: Binding(get: { hyper.enabled }, set: { value in model.change { $0.hyper.enabled = value } })) {
                Text("Hyper key", comment: "Settings → Keyboard: switch for the Hyper key, a key that held acts as Control, Option, Shift and Command together.")
            }
            if hyper.enabled {
                Picker(selection: Binding(get: { hyper.key }, set: { value in model.change { $0.hyper.key = value } })) {
                    ForEach(HyperKeyChoice.allCases, id: \.self) { key in Text(key.title).tag(key) }
                } label: {
                    Text("Key", comment: "Settings → Keyboard: picker for which key is the Hyper key or the Super key.")
                }
                Picker(selection: Binding(get: { hyper.tap }, set: { value in model.change { $0.hyper.tap = value } })) {
                    Text("Escape", comment: "Settings → Keyboard → Hyper: pressed alone, the key gives Escape.").tag(HyperTap.escape)
                    Text("Nothing", comment: "Settings → Keyboard: pressed alone, the key does nothing.").tag(HyperTap.nothing)
                    if hyper.key != .capsLock {
                        Text("The key itself", comment: "Settings → Keyboard → Hyper: pressed alone, the key is typed as it is.").tag(HyperTap.itself)
                    }
                } label: {
                    Text("Pressed alone", comment: "Settings → Keyboard: picker for what the Hyper key or the Super key does when it is pressed and let go with no other key.")
                }
                ForEach(model.problems(of: .hyper), id: \.self) { problem in
                    WarningLabel(problem.message, symbol: "exclamationmark.triangle")
                }
                if hyper.key == .capsLock {
                    Text("Dexterity changes Caps Lock to a key nothing else uses while Hyper is on, and gives it back when Hyper is off or Dexterity quits.", comment: "Settings → Keyboard → Hyper: what happens to Caps Lock.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Hyper", comment: "Settings → Keyboard: heading of the Hyper key section.")
        } footer: {
            Text("Held with another key, it acts as ⌃⌥⇧⌘ together. Use it in shortcut rules as a modifier of its own.", comment: "Settings → Keyboard → Hyper: what the Hyper key does. The symbols are Control, Option, Shift and Command.")
        }
    }

    // MARK: - Super

    private var superSection: some View {
        Section {
            Toggle(isOn: Binding(get: { superKey.enabled }, set: { value in model.change { $0.super.enabled = value } })) {
                Text("Super key", comment: "Settings → Keyboard: switch for the Super key, a key that held acts as a combination of modifiers the user chose.")
            }
            if superKey.enabled {
                Picker(selection: Binding(get: { superKey.key }, set: { value in model.change { $0.super.key = value } })) {
                    ForEach(HyperKeyChoice.allCases, id: \.self) { key in Text(key.title).tag(key) }
                } label: {
                    Text("Key", comment: "Settings → Keyboard: picker for which key is the Hyper key or the Super key.")
                }
                LabeledContent {
                    HStack(spacing: 10) {
                        ForEach(KeyModifier.allCases, id: \.self) { modifier in
                            Toggle(isOn: Binding(
                                get: { superKey.modifiers.contains(ModifierKeys(modifier)) },
                                set: { on in model.change { if on { $0.super.modifiers.insert(ModifierKeys(modifier)) } else { $0.super.modifiers.remove(ModifierKeys(modifier)) } } }
                            )) {
                                Text(modifier.symbol)
                            }
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(modifierName(modifier))
                        }
                    }
                } label: {
                    Text("Held, it acts as", comment: "Settings → Keyboard → Super: label of the four modifier checkboxes the held key acts as.")
                }
                tapRow
                appsRows
                ForEach(model.problems(of: .super), id: \.self) { problem in
                    WarningLabel(problem.message, symbol: "exclamationmark.triangle")
                }
                if superKey.key == .capsLock {
                    Text("Dexterity changes Caps Lock to a key nothing else uses while Super is on, and gives it back when Super is off or Dexterity quits. In the apps listed below that key does nothing.", comment: "Settings → Keyboard → Super: what happens to Caps Lock.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Super", comment: "Settings → Keyboard: heading of the Super key section.")
        } footer: {
            Text("Held with another key, it acts as the modifiers you choose. Pressed alone, it can type a key of its own.", comment: "Settings → Keyboard → Super: what the Super key does.")
        }
    }

    private func modifierName(_ modifier: KeyModifier) -> String {
        switch modifier {
        case .ctrl: return String(localized: "Control", comment: "The Control modifier key, as macOS names it.")
        case .opt: return String(localized: "Option", comment: "The Option modifier key, as macOS names it.")
        case .shift: return String(localized: "Shift", comment: "The Shift modifier key, as macOS names it.")
        case .cmd: return String(localized: "Command", comment: "The Command modifier key, as macOS names it.")
        }
    }

    /// Nothing, or a key (with its modifiers).
    @ViewBuilder private var tapRow: some View {
        let typed = superKey.tap
        Picker(selection: Binding(
            get: { typed != nil },
            set: { on in model.change { $0.super.tap = on ? (superKey.tap ?? KeyCombo(key: "escape", modifiers: [])) : nil } }
        )) {
            Text("Nothing", comment: "Settings → Keyboard: pressed alone, the key does nothing.").tag(false)
            Text("Types a key", comment: "Settings → Keyboard → Super: pressed alone, the key types a key the user picks.").tag(true)
        } label: {
            Text("Pressed alone", comment: "Settings → Keyboard: picker for what the Hyper key or the Super key does when it is pressed and let go with no other key.")
        }
        if let typed {
            Picker(selection: Binding(
                get: { KeyCodes.byName[typed.key] != nil ? typed.key : "escape" },
                set: { name in model.change { $0.super.tap = KeyCombo(key: name, modifiers: typed.modifiers) } }
            )) {
                ForEach(SuperSettings.tapKeyChoices(including: typed.key), id: \.self) { name in Text(KeyCodes.displayName(for: name)).tag(name) }
            } label: {
                Text("Key", comment: "Settings → Keyboard: picker for which key is the Hyper key or the Super key.")
            }
            LabeledContent {
                HStack(spacing: 10) {
                    ForEach(KeyModifier.allCases, id: \.self) { modifier in
                        Toggle(isOn: Binding(
                            get: { typed.modifiers.contains(modifier) },
                            set: { on in
                                model.change {
                                    var list = typed.modifiers.filter { $0 != modifier }
                                    if on { list.append(modifier) }
                                    $0.super.tap = KeyCombo(key: typed.key, modifiers: list)
                                }
                            }
                        )) {
                            Text(modifier.symbol)
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(modifierName(modifier))
                    }
                }
            } label: {
                Text("With", comment: "Settings → Keyboard → Super: label of the four modifier checkboxes of the key it types when pressed alone.")
            }
        }
    }

    @ViewBuilder private var appsRows: some View {
        Text("Stays an ordinary key in these apps", comment: "Settings → Keyboard → Super: heading over the list of apps where the Super key is not used.")
            .font(.subheadline)
        ForEach(superKey.ordinaryApps, id: \.self) { bundleID in
            HStack {
                AppLabel(bundleID: bundleID)
                Spacer()
                Button {
                    model.change { $0.super.ordinaryApps.removeAll { $0 == bundleID } }
                } label: {
                    Label("Remove \(apps.catalog.displayName(for: bundleID))", systemImage: "minus.circle")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
        }
        Button("Add App…") { showPicker = true }
            .disabled(superKey.ordinaryApps.count >= SuperSettings.maxApps)
            .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                AppPicker(excluding: Set(superKey.ordinaryApps)) { bundleID in
                    model.change { $0.super.ordinaryApps.append(bundleID) }
                    showPicker = false
                }
            }
    }
}
