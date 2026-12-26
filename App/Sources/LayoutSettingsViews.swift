import AppKit
import Combine
import DexterityCore
import SwiftUI

/// The state of Settings → Keyboard → keyboard layouts (#110, ADR-0055). It only sends commands (ADR-0003): `getLayoutSettings`
/// reads what the engine has, `saveLayoutSettings` writes and applies it, the switch is `setModuleEnabled`.
final class LayoutSettingsModel: ObservableObject {
    @Published private(set) var state = LayoutSettingsState(settings: LayoutModuleSettings(), problems: [], layouts: [], enabled: false)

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

    var settings: LayoutModuleSettings { state.settings }

    /// The tab opened, or Dexterity came to the front (the layouts switched on may have changed).
    func load() {
        guard case .layoutSettings(let next) = app.engine.execute(.getLayoutSettings, from: .ui) else { return }
        if next != state { state = next }
    }

    func setEnabled(_ enabled: Bool) {
        app.run(.setModuleEnabled(moduleID: "layouts", enabled: enabled))
        load()
    }

    func change(_ edit: (inout LayoutModuleSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        app.run(.saveLayoutSettings(settings: next))
        load()
    }

    /// Whether a chosen layout is an input method that composes text.
    var choosesComposing: Bool {
        let chosen = Set(settings.apps.map(\.layout) + [settings.otherApps].compactMap { $0 })
        return state.layouts.contains { $0.composes && chosen.contains($0.id) }
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

/// Settings → Keyboard: the module "Keyboard layouts".
struct LayoutSettingsSections: View {
    @ObservedObject var model: LayoutSettingsModel
    @EnvironmentObject var apps: InstalledApps
    @State private var showPicker = false

    private var settings: LayoutModuleSettings { model.settings }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.state.enabled }, set: { model.setEnabled($0) })) {
                Text("Keyboard layout per app, and a label after a change", comment: "Settings → Keyboard: switch of the module “Keyboard layouts”. A keyboard layout is what macOS calls an input source.")
            }
            WarningLabel(symbol: "info.circle") {
                Text("In System Settings → Keyboard → Text Input → Edit, turn off “Automatically switch to a document’s input source”. With it on, macOS and Dexterity switch against each other.", comment: "Settings → Keyboard → keyboard layouts: a macOS setting that must be off. Use the names exactly as System Settings shows them in this language.")
            }
            .font(.caption)
            Button {
                LayoutSettingsModel.openKeyboardSettings()
            } label: {
                Text("Open Keyboard Settings", comment: "Settings → Keyboard → keyboard layouts: button that opens System Settings → Keyboard.")
            }
        } header: {
            Text("Keyboard layouts", comment: "Settings → Keyboard: heading of the section about keyboard layouts (input sources).")
        }
        Section {
            // Two lists in one section: their ids must differ, or a row is drawn as another one.
            ForEach(rows(settings.apps, "app"), id: \.id) { row in
                let index = row.index, line = row.value
                HStack {
                    AppLabel(bundleID: line.app)
                    Spacer()
                    layoutPicker(Binding(get: { line.layout }, set: { value in
                        model.change { if $0.apps.indices.contains(index) { $0.apps[index].layout = value } }
                    }))
                    .labelsHidden()
                    .fixedSize()
                    Button {
                        model.change { if $0.apps.indices.contains(index) { $0.apps.remove(at: index) } }
                    } label: {
                        Label("Remove \(apps.catalog.displayName(for: line.app))", systemImage: "minus.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove")
                }
            }
            Button("Add App…") { showPicker = true }
                .disabled(model.state.layouts.isEmpty)
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                    AppPicker(excluding: Set(settings.apps.map(\.app))) { bundleID in
                        // The first layout, to be changed in the row.
                        if let first = model.state.layouts.first {
                            model.change { $0.apps.append(AppLayout(app: bundleID, layout: first.id)) }
                        }
                        showPicker = false
                    }
                    .environmentObject(apps)
                }
            Picker(selection: Binding(get: { settings.otherApps ?? "" }, set: { value in
                model.change { $0.otherApps = value.isEmpty ? nil : value }
            })) {
                Text("Leave the layout as it is", comment: "Settings → Keyboard → keyboard layouts: the choice for all apps that are not in the list.").tag("")
                layoutOptions(selected: settings.otherApps ?? "")
            } label: {
                Text("All other apps", comment: "Settings → Keyboard → keyboard layouts: picker for the layout of every app that is not in the list.")
            }
            Toggle(isOn: Binding(get: { settings.remember }, set: { value in model.change { $0.remember = value } })) {
                Text("Remember the last layout of each app", comment: "Settings → Keyboard → keyboard layouts: switch.")
                Text("Kept in memory only, and forgotten when Dexterity quits or this module is switched off.", comment: "Settings → Keyboard → keyboard layouts: under “Remember the last layout of each app”.")
            }
            ForEach(rows(model.state.problems, "problem"), id: \.id) { row in
                let problem = row.value
                WarningLabel(problem.message(appName: problem.app.map { apps.catalog.displayName(for: $0) } ?? ""))
                    .font(.caption)
            }
            if model.choosesComposing {
                WarningLabel(symbol: "info.circle") {
                    Text("This input method composes text: macOS may finish the switch only after a click in the text.", comment: "Note under the action Switch keyboard layout, for an input method such as Chinese, Japanese or Korean.")
                }
                .font(.caption)
            }
        } header: {
            Text("Layout for each app", comment: "Settings → Keyboard → keyboard layouts: heading of the list of apps with a layout.")
        } footer: {
            Text("An app gets its layout when it comes to the front. A layout you then choose yourself stays until the app comes to the front again. An app in the list always gets its own layout, also while the last layout of each app is remembered.", comment: "Settings → Keyboard → keyboard layouts: how the list works.")
        }
        Section {
            Picker(selection: Binding(get: { settings.labelPlace }, set: { value in model.change { $0.labelPlace = value } })) {
                Text("At the text cursor", comment: "Settings → Keyboard → layout label: where the label is shown.").tag(LayoutLabelPlace.textCursor)
                Text("At the pointer", comment: "Settings → Keyboard → layout label: where the label is shown. The pointer is the mouse pointer.").tag(LayoutLabelPlace.pointer)
                Text("In the middle of the screen", comment: "Settings → Keyboard → layout label: where the label is shown.").tag(LayoutLabelPlace.middle)
                Text("Do not show", comment: "Settings → Keyboard → layout label: the label is not shown at all.").tag(LayoutLabelPlace.off)
            } label: {
                Text("Show the label", comment: "Settings → Keyboard → layout label: picker for where the label is shown.")
            }
            if settings.labelPlace != .off {
                LabeledContent {
                    Slider(value: Binding(get: { settings.labelSeconds }, set: { value in model.change { $0.labelSeconds = value } }),
                           in: LayoutModuleSettings.labelSecondsRange, step: 0.1)
                        .frame(maxWidth: 220)
                } label: {
                    Text("Label time: \(settings.labelSeconds, specifier: "%.1f") s", comment: "Settings → Keyboard → layout label: how long the label stays. %.1f is a number of seconds, “s” stands for seconds.")
                }
            }
        } header: {
            Text("Layout label", comment: "Settings → Keyboard: heading of the section about the small label with the layout's short name.")
        } footer: {
            Text("A short name of the layout, such as DE or UK, after every change. Where the text cursor is not known (without “\(AccessibilityPane.current.name)”, or in some apps), the label is at the text field or at the pointer.", comment: "Settings → Keyboard → layout label: what it shows and where it goes when the text cursor cannot be found. The value is the name of the pane in System Settings → Privacy & Security.")
        }
    }

    private func rows<Value>(_ values: [Value], _ kind: String) -> [(id: String, index: Int, value: Value)] {
        values.enumerated().map { (id: "\(kind)-\($0.offset)", index: $0.offset, value: $0.element) }
    }

    private func layoutPicker(_ selection: Binding<String>) -> some View {
        Picker(selection: selection) {
            layoutOptions(selected: selection.wrappedValue)
        } label: {
            Text("Keyboard layouts", comment: "Settings → Keyboard: heading of the section about keyboard layouts (input sources).")
        }
    }

    @ViewBuilder
    private func layoutOptions(selected: String) -> some View {
        ForEach(model.state.layouts) { layout in
            Text(verbatim: layout.name).tag(layout.id)
        }
        // A chosen layout that is gone stays shown as what it is, not as another one.
        if !selected.isEmpty, !model.state.layouts.contains(where: { $0.id == selected }) {
            Text("Not switched on", comment: "Settings → Keyboard → keyboard layouts: shown in a picker for a chosen layout (input source) that is no longer switched on in System Settings.").tag(selected)
        }
    }
}
