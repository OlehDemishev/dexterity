import SwiftUI
import DexterityCore

/// Keyboard section (#112, ADR-0060): the lock for cleaning.
struct CleaningSections: View {
    @ObservedObject var model: CleaningModel

    private var settings: CleaningLockSettings { model.settings }

    var body: some View {
        Section {
            LabeledContent {
                Slider(value: Binding(get: { settings.minutes }, set: { value in model.change { $0.minutes = value } }),
                       in: CleaningLockSettings.timeRange, step: 0.5)
                    .frame(maxWidth: 220)
            } label: {
                Text("Ends by itself after \(settings.minutes, specifier: "%.1f") min", comment: "Keyboard section → Cleaning: how long the lock lasts. %.1f is a number of minutes, “min” stands for minutes.")
            }
            Toggle(isOn: Binding(get: { settings.locksPointer }, set: { value in model.change { $0.locksPointer = value } })) {
                Text("Lock the trackpad and mouse too", comment: "Keyboard section → Cleaning: switch; then clicks and scrolling do nothing while the lock lasts.")
            }
            Picker(selection: Binding(get: { settings.screen }, set: { value in model.change { $0.screen = value } })) {
                Text("Black screens", comment: "Keyboard section → Cleaning: every screen turns black, so dirt can be seen.").tag(CleaningScreen.black)
                Text("A small sign", comment: "Keyboard section → Cleaning: only a small window says that the keyboard is locked.").tag(CleaningScreen.sign)
            } label: {
                Text("While locked", comment: "Keyboard section → Cleaning: picker for what the screen shows while the lock lasts.")
            }
            Button {
                model.start()
            } label: {
                Text("Lock Keyboard for Cleaning", comment: "Menu item and button: locks the keyboard for a while, so it can be wiped.")
            }
            .disabled(!model.moduleRunning)
            if !model.moduleRunning {
                WarningLabel(String(localized: "The keyboard module is off or has no access, so nothing can be locked.", comment: "Keyboard section → Cleaning: why the button does nothing."),
                             symbol: "exclamationmark.triangle")
            }
        } header: {
            Text("Cleaning", comment: "Keyboard section: heading of the section of the lock for cleaning the keyboard.")
        } footer: {
            Text("While locked, keys do nothing and no rule runs. Holding both ⌘ keys for 3 seconds ends it early. The power button, Touch ID, volume, brightness and media keys and trackpad system gestures go on working.", comment: "Keyboard section → Cleaning: what the lock does. Use macOS's own words for Touch ID and the power button.")
        }
    }
}
