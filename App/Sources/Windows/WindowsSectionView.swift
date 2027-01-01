import SwiftUI
import DexterityCore

/// The section Windows (ADR-0066).
struct WindowsSectionView: View {
    let app: AppModel
    @State private var settings = WindowSettings()
    @State private var macOSTiles = false
    @State private var layouts: [WindowLayout] = []
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            SectionHead(title: MainSection.windows.title)
            SectionMessage()
            Form {
                Section {
                    Stepper(value: Binding(get: { settings.gap }, set: { value in change { $0.gap = value } }),
                            in: WindowSettings.gaps, step: 4) {
                        Text("Gap between windows: \(settings.gap) points", comment: "Section Windows: space left between windows and at the edges of the screen.")
                    }
                    Toggle(isOn: Binding(get: { settings.cycle }, set: { value in change { $0.cycle = value } })) {
                        Text("The same half again changes its width", comment: "Section Windows: switch.")
                        Text("A window that is already in the left or right half goes on to a third, then to two thirds.", comment: "Section Windows: under the switch.")
                    }
                } header: {
                    Text("Moving windows", comment: "Section Windows: heading of the settings of the action “Move window”.")
                } footer: {
                    Text("Choose where a window goes in a rule, with the action “Move window” or “Move window to an area”.", comment: "Section Windows: how to use it.")
                        .lookNote()
                }
                Section {
                    ForEach(layouts, id: \.name) { layout in
                        LabeledContent {
                            Button { run(.restoreWindowLayout(name: layout.name)) } label: {
                                Text("Restore", comment: "Section Windows: button that puts windows back as a saved layout has them.")
                            }
                            Button(role: .destructive) { run(.deleteWindowLayout(name: layout.name)) } label: { Text("Delete") }
                        } label: {
                            Text(verbatim: layout.name)
                            Toggle(isOn: Binding(get: { layout.automatic }, set: { run(.setWindowLayoutAutomatic(name: layout.name, on: $0)) })) {
                                Text("Put back when these displays are connected", comment: "Section Windows: switch of a saved layout.")
                            }
                            .toggleStyle(.checkbox)
                            Toggle(isOn: Binding(get: { layout.opens == true }, set: { run(.setWindowLayoutOpensApps(name: layout.name, on: $0)) })) {
                                Text("Open apps that are not running", comment: "Section Windows: switch of a saved layout.")
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    HStack {
                        TextField(text: $newName) {
                            Text("Name", comment: "Section Windows: field for the name of a new layout.")
                        }
                        Button {
                            run(.saveWindowLayout(name: newName))
                            newName = ""
                        } label: {
                            Text("Save Windows as They Are", comment: "Section Windows: button that saves a layout.")
                        }
                        .disabled(WindowLayout.cleaned(newName).isEmpty)
                    }
                } header: {
                    Text("Layouts", comment: "Section Windows: heading of the saved window layouts.")
                } footer: {
                    Text("A layout remembers which app’s window was where, never a title. A window that is not open is left out. A rule can restore one.", comment: "Section Windows: how layouts work.")
                        .lookNote()
                }
                Section {
                    Picker(selection: Binding(get: { settings.switcher }, set: { value in change { $0.switcher = value } })) {
                        ForEach(SwitcherShortcut.allCases, id: \.self) { shortcut in
                            if shortcut == .off {
                                Text("Off", comment: "Section Windows: the switcher of windows has no shortcut.").tag(shortcut)
                            } else {
                                Text(verbatim: shortcut.label).tag(shortcut)
                            }
                        }
                    } label: {
                        Text("Switch windows with", comment: "Section Windows: picker of the shortcut that shows the open windows.")
                        Text("Press it again to go on, add ⇧ to go back, let go to pick, Escape ends. ⌘Tab stays as it is.", comment: "Section Windows: under the shortcut picker.")
                    }
                    Toggle(isOn: Binding(get: { settings.switcherFrontApp }, set: { value in change { $0.switcherFrontApp = value } })) {
                        Text("Only the windows of the app in front", comment: "Section Windows: switch.")
                    }
                    .disabled(settings.switcher == .off)
                    Toggle(isOn: Binding(get: { settings.switcherPictures }, set: { value in change { $0.switcherPictures = value } })) {
                        Text("Pictures of the windows", comment: "Section Windows: switch for the switcher of windows.")
                        Text("macOS asks for Screen Recording. The pictures are only shown, never kept.", comment: "Section Windows: under the switch.")
                    }
                    if settings.switcherPictures, !app.system.screenRecordingGranted() {
                        WarningLabel(String(localized: "No pictures are shown until Screen Recording is allowed in System Settings → Privacy & Security.", comment: "Section Windows: warning."))
                        Button("Open System Settings…") { app.system.openPrivacySettings(.screenRecording) }
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { settings.edges }, set: { value in change { $0.edges = value } })) {
                        Text("Drag a window to an edge or a corner", comment: "Section Windows: switch.")
                        Text("The sides give halves, the top the whole screen, the corners quarters. You see the place before you let go.", comment: "Section Windows: under the switch.")
                    }
                    if settings.edges {
                        ForEach(WindowSettings.edgesWithAreas, id: \.self) { edge in
                            edgeArea(edge)
                        }
                    }
                    if macOSTiles && settings.edges {
                        WarningLabel(String(localized: "macOS tiles dragged windows itself, so this stays off. To use it, turn tiling by dragging off in System Settings → Desktop & Dock.", comment: "Section Windows: warning."))
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { settings.greenFills }, set: { value in change { $0.greenFills = value } })) {
                        Text("The green button fills the screen", comment: "Section Windows: switch.")
                        Text("A click makes the window as large as the screen instead of going full screen. Hold ⌥ for macOS’s own button.", comment: "Section Windows: under the switch.")
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { settings.dockMinimizes }, set: { value in change { $0.dockMinimizes = value } })) {
                        Text("A click on the Dock icon minimizes", comment: "Section Windows: switch.")
                        Text("Click the Dock icon of the app in front and its window goes into the Dock.", comment: "Section Windows: under the switch.")
                    }
                    Toggle(isOn: Binding(get: { settings.dockPreviews }, set: { value in change { $0.dockPreviews = value } })) {
                        Text("Pictures of windows in the Dock", comment: "Section Windows: switch.")
                        Text("Rest the pointer on an app’s Dock icon to see its windows; click one to bring it forward. macOS asks for Screen Recording.", comment: "Section Windows: under the switch.")
                    }
                    if settings.dockPreviews, !app.system.screenRecordingGranted() {
                        WarningLabel(String(localized: "No pictures are shown until Screen Recording is allowed in System Settings → Privacy & Security.", comment: "Section Windows: warning."))
                        Button("Open System Settings…") { app.system.openPrivacySettings(.screenRecording) }
                    }
                }
                Section {
                    ForEach([KeyModifier.ctrl, .opt, .shift, .cmd], id: \.self) { key in
                        Toggle(isOn: Binding(get: { settings.drag.contains(key) }, set: { on in
                            change { if on { $0.drag.insert(key) } else { $0.drag.remove(key) } }
                        })) { name(of: key) }
                    }
                } header: {
                    Text("Move and resize by dragging", comment: "Section Windows: heading.")
                } footer: {
                    Text("Hold exactly the chosen keys and drag anywhere in a window: the left button moves it, the right button resizes it. With no key chosen this is off.", comment: "Section Windows: how dragging works.")
                        .lookNote()
                }
            }
            .lookForm()
        }
        .tint(Look.accentFill)
        .onAppear(perform: load)
    }

    private func name(of key: KeyModifier) -> Text {
        switch key {
        case .ctrl: return Text(verbatim: "⌃ Control")
        case .opt: return Text(verbatim: "⌥ Option")
        case .shift: return Text(verbatim: "⇧ Shift")
        case .cmd: return Text(verbatim: "⌘ Command")
        }
    }

    @ViewBuilder
    private func edgeArea(_ edge: SnapPosition) -> some View {
        Toggle(isOn: Binding(get: { settings.edgeAreas[edge.rawValue] != nil }, set: { on in
            change { $0.edgeAreas[edge.rawValue] = on ? GridArea() : nil }
        })) {
            switch edge {
            case .leftHalf: Text("Own area for the left edge", comment: "Section Windows: switch.")
            case .rightHalf: Text("Own area for the right edge", comment: "Section Windows: switch.")
            default: Text("Own area for the top edge", comment: "Section Windows: switch.")
            }
        }
        if let area = settings.edgeAreas[edge.rawValue] {
            GridAreaPicker(area: area) { new in change { $0.edgeAreas[edge.rawValue] = new } }
        }
    }

    private func change(_ edit: (inout WindowSettings) -> Void) {
        var next = settings
        edit(&next)
        save(next)
    }

    private func run(_ command: Command) {
        app.run(command)
        load()
    }

    private func load() {
        if case .windowLayouts(let current) = app.run(.getWindowLayouts) { layouts = current }
        if case .windowSettings(let current, let tiles) = app.run(.getWindowSettings) {
            settings = current
            macOSTiles = tiles
        }
    }

    private func save(_ next: WindowSettings) {
        app.run(.saveWindowSettings(next))
        load()
    }
}
