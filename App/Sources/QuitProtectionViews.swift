import SwiftUI
import DexterityCore

/// Keyboard section (#112, ADR-0060): protection from ⌘Q and ⌘W. Every change is the command `saveQuitProtection`.
struct QuitProtectionSections: View {
    @ObservedObject var model: QuitProtectionModel
    @EnvironmentObject var apps: InstalledApps
    @State private var showPicker = false

    private var settings: QuitProtectionSettings { model.settings }

    var body: some View {
        Section {
            modePicker(Binding(get: { settings.quit }, set: { value in model.change { $0.quit = value } })) {
                Text("Quit (⌘Q)", comment: "Keyboard section → Quit and close protection: picker for what ⌘Q needs before it quits an app. Use macOS's own word for Quit.")
            }
            modePicker(Binding(get: { settings.close }, set: { value in model.change { $0.close = value } })) {
                Text("Close (⌘W)", comment: "Keyboard section → Quit and close protection: picker for what ⌘W needs before it closes a window. Use macOS's own word for Close.")
            }
            if settings.quit == .hold || settings.close == .hold {
                LabeledContent {
                    Slider(value: Binding(get: { settings.holdTime }, set: { value in model.change { $0.holdTime = value } }),
                           in: QuitProtectionSettings.holdTimeRange, step: 0.1)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Hold time: \(settings.holdTime, specifier: "%.1f") s", comment: "Keyboard section → Quit and close protection: how long ⌘Q or ⌘W must be held. %.1f is a number of seconds, “s” stands for seconds.")
                }
            }
            if settings.quit == .pressTwice || settings.close == .pressTwice {
                LabeledContent {
                    Slider(value: Binding(get: { settings.secondPressTime }, set: { value in model.change { $0.secondPressTime = value } }),
                           in: QuitProtectionSettings.secondPressRange, step: 0.1)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Time for the second press: \(settings.secondPressTime, specifier: "%.1f") s", comment: "Keyboard section → Quit and close protection: how soon after the first press of ⌘Q or ⌘W the second must come. %.1f is a number of seconds, “s” stands for seconds.")
                }
            }
            if settings.isOn {
                appsRows
            }
            ForEach(model.problems, id: \.self) { problem in
                WarningLabel(problem.message, symbol: "exclamationmark.triangle")
            }
        } header: {
            Text("Quit and close protection", comment: "Keyboard section: heading of the section that keeps ⌘Q and ⌘W from quitting or closing by accident.")
        } footer: {
            Text("The shortcut is held back until you hold it or press it twice; with Shift, Option or Control added it is left alone. Your own rule for the same keys comes first. Quitting from a menu or a rule is not held back.", comment: "Keyboard section → Quit and close protection: what it does.")
        }
        Section {
            Picker(selection: Binding(get: { settings.debounce }, set: { value in model.change { $0.debounce = value } })) {
                Text("Off", comment: "Keyboard section → Worn keyboard: doubled letters are not dropped.").tag(0.0)
                ForEach(KeyDebounce.choices, id: \.self) { window in
                    Text("Within \(Int((window * 1000).rounded())) ms", comment: "Keyboard section → Worn keyboard: a second press this soon is dropped. The value is a number of milliseconds.").tag(window)
                }
            } label: {
                Text("Drop doubled letters", comment: "Keyboard section → Worn keyboard: picker.")
            }
        } header: {
            Text("Worn keyboard", comment: "Keyboard section: heading for dropping repeated letters.")
        } footer: {
            Text("A key pressed again this soon after it was let go is ignored, for every keyboard. Choose the shortest time that helps.", comment: "Keyboard section → Worn keyboard: what it does.")
        }
    }

    private func modePicker<Label: View>(_ selection: Binding<QuitProtectionMode>, @ViewBuilder label: () -> Label) -> some View {
        Picker(selection: selection) {
            Text("Off", comment: "Keyboard section → Quit and close protection: the shortcut is not held back.").tag(QuitProtectionMode.off)
            Text("Hold", comment: "Keyboard section → Quit and close protection: the shortcut must be held.").tag(QuitProtectionMode.hold)
            Text("Press twice", comment: "Keyboard section → Quit and close protection: the shortcut must be pressed twice.").tag(QuitProtectionMode.pressTwice)
        } label: {
            label()
        }
    }

    @ViewBuilder private var appsRows: some View {
        Picker(selection: Binding(get: { settings.appsRule }, set: { value in model.change { $0.appsRule = value } })) {
            Text("All apps except these", comment: "Keyboard section → Quit and close protection: every app is protected but the listed ones.").tag(QuitProtectionApps.allExceptListed)
            Text("Only these apps", comment: "Keyboard section → Quit and close protection: only the listed apps are protected.").tag(QuitProtectionApps.onlyListed)
        } label: {
            Text("Protected apps", comment: "Keyboard section → Quit and close protection: picker for which apps are protected.")
        }
        ForEach(Array(settings.apps.enumerated()), id: \.offset) { index, bundleID in
            HStack {
                AppLabel(bundleID: bundleID)
                Spacer()
                Button {
                    // The row may be gone already (a second click, a change of the file).
                    model.change { if $0.apps.indices.contains(index), $0.apps[index] == bundleID { $0.apps.remove(at: index) } }
                } label: {
                    Label("Remove \(apps.catalog.displayName(for: bundleID))", systemImage: "minus.circle")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
        }
        Button("Add App…") { showPicker = true }
            .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
                AppPicker(excluding: Set(settings.apps)) { bundleID in
                    model.change { $0.apps.append(bundleID) }
                    showPicker = false
                }
            }
    }
}
