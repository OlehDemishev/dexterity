import Combine
import DexterityCore
import SwiftUI

/// The state of Keyboard section → Menu Shortcuts (#113, ADR-0057). It only sends commands (ADR-0003):
/// `getMenuShortcutsSettings` reads, `saveMenuShortcutsSettings` writes and applies, the switch is `setModuleEnabled`.
final class MenuShortcutsModel: ObservableObject {
    @Published private(set) var state = MenuShortcutsSettingsState(settings: MenuShortcutsSettings(), enabled: false,
                                                                   keyboardRunning: true)

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
        // A module switched elsewhere, or a module's file changed outside.
        app.$modules.removeDuplicates().map { _ in () }
            .merge(with: app.$status.map(\.keyRemapsRevision).removeDuplicates().map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.load() } }
            .store(in: &cancellables)
    }

    var settings: MenuShortcutsSettings { state.settings }

    func load() {
        guard case .menuShortcutsSettings(let next) = app.engine.execute(.getMenuShortcutsSettings, from: .ui) else { return }
        if next != state { state = next }
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "menushortcuts", enabled: enabled))
        load()
    }

    func change(_ edit: (inout MenuShortcutsSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        app.run(.saveMenuShortcutsSettings(settings: next))
        load()
    }
}

/// The page Menu Shortcuts of the section Keyboard.
struct MenuShortcutsPage: View {
    let model: MenuShortcutsModel

    var body: some View {
        Form {
            MenuShortcutsSwitchSection(model: model)
            MenuShortcutsHoldSection(model: model)
            MenuShortcutsExceptionSection(model: model)
        }
        .lookForm()
    }
}

private struct MenuShortcutsSwitchSection: View {
    @ObservedObject var model: MenuShortcutsModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Show an app’s shortcuts while you hold Command", comment: "Keyboard section → Menu Shortcuts: switch of the module. Command is the ⌘ key.")
                Text("A panel lists the keyboard shortcuts that are in the menus of the app in front. It only shows them: it takes no click and keeps no key.", comment: "Keyboard section → Menu Shortcuts: what the module does.")
            }
            if model.state.enabled, !model.state.keyboardRunning {
                WarningLabel(String(localized: "The keyboard module is off or has no access, so holding Command shows nothing.", comment: "Keyboard section → Menu Shortcuts: warning."))
            }
        } header: {
            Text("Menu shortcuts", comment: "Keyboard section: heading of the settings of the panel with an app's menu shortcuts.")
        } footer: {
            Text("The action “Show menu shortcuts” of a rule shows the same panel from any gesture or key. It then stays until Escape, a click, any key or the same trigger again.", comment: "Keyboard section → Menu Shortcuts: the other way to open the panel. “Show menu shortcuts” is the name of the action.")
        }
    }
}

private struct MenuShortcutsHoldSection: View {
    @ObservedObject var model: MenuShortcutsModel

    var body: some View {
        let settings = model.settings
        Section {
            LabeledContent {
                Slider(value: Binding(get: { settings.holdSeconds }, set: { value in model.change { $0.holdSeconds = value } }),
                       in: MenuShortcutsSettings.holdRange, step: 0.25)
                    .frame(maxWidth: 220)
            } label: {
                Text("Hold for \(settings.holdSeconds, specifier: "%.2f") s", comment: "Keyboard section → Menu Shortcuts: how long the Command key is held before the panel appears. %.2f is a number of seconds, “s” stands for seconds.")
            }
            Picker(selection: Binding(get: { settings.side }, set: { value in model.change { $0.side = value } })) {
                Text("Either one", comment: "Keyboard section → Menu Shortcuts: either of the two Command keys opens the panel.").tag(CommandSide.either)
                Text("The left one", comment: "Keyboard section → Menu Shortcuts: only the left Command key opens the panel.").tag(CommandSide.left)
                Text("The right one", comment: "Keyboard section → Menu Shortcuts: only the right Command key opens the panel.").tag(CommandSide.right)
            } label: {
                Text("Command key", comment: "Keyboard section → Menu Shortcuts: picker for which Command key opens the panel.")
            }
            Toggle(isOn: Binding(get: { settings.showAppleMenu }, set: { value in model.change { $0.showAppleMenu = value } })) {
                Text("Include the Apple menu", comment: "Keyboard section → Menu Shortcuts: switch. The Apple menu is the menu with the Apple sign at the left of the menu bar.")
            }
        } header: {
            Text("Holding Command", comment: "Keyboard section → Menu Shortcuts: heading of the settings of the hold.")
        }
    }
}

private struct MenuShortcutsExceptionSection: View {
    @ObservedObject var model: MenuShortcutsModel
    @EnvironmentObject var apps: InstalledApps
    @State private var showPicker = false

    var body: some View {
        let exceptions = model.settings.exceptions
        Section {
            ForEach(exceptions, id: \.self) { bundleID in
                HStack {
                    AppLabel(bundleID: bundleID)
                    Spacer()
                    Button {
                        model.change { $0.exceptions.removeAll { $0 == bundleID } }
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
                    AppPicker(excluding: Set(exceptions)) { bundleID in
                        model.change { $0.exceptions.append(bundleID) }
                        showPicker = false
                    }
                    .environmentObject(apps)
                }
        } header: {
            Text("Apps where holding does nothing", comment: "Keyboard section → Menu Shortcuts: heading of the list of excluded apps.")
        } footer: {
            Text("For games and apps in which you hold Command for something else. The action still works there.", comment: "Keyboard section → Menu Shortcuts: under the list of excluded apps.")
        }
    }
}
