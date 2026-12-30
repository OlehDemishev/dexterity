import SwiftUI
import DexterityCore

/// The section Windows (ADR-0066).
struct WindowsSectionView: View {
    let app: AppModel
    @State private var settings = WindowSettings()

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

    private func change(_ edit: (inout WindowSettings) -> Void) {
        var next = settings
        edit(&next)
        save(next)
    }

    private func load() {
        if case .windowSettings(let current) = app.run(.getWindowSettings) { settings = current }
    }

    private func save(_ next: WindowSettings) {
        app.run(.saveWindowSettings(next))
        load()
    }
}
