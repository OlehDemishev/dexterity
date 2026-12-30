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
                    Stepper(value: Binding(get: { settings.gap }, set: { save(WindowSettings(gap: $0, cycle: settings.cycle)) }),
                            in: WindowSettings.gaps, step: 4) {
                        Text("Gap between windows: \(settings.gap) points", comment: "Section Windows: space left between windows and at the edges of the screen.")
                    }
                    Toggle(isOn: Binding(get: { settings.cycle }, set: { save(WindowSettings(gap: settings.gap, cycle: $0)) })) {
                        Text("The same half again changes its width", comment: "Section Windows: switch.")
                        Text("A window that is already in the left or right half goes on to a third, then to two thirds.", comment: "Section Windows: under the switch.")
                    }
                } header: {
                    Text("Moving windows", comment: "Section Windows: heading of the settings of the action “Move window”.")
                } footer: {
                    Text("Choose where a window goes in a rule, with the action “Move window” or “Move window to an area”.", comment: "Section Windows: how to use it.")
                        .lookNote()
                }
            }
            .lookForm()
        }
        .tint(Look.accentFill)
        .onAppear(perform: load)
    }

    private func load() {
        if case .windowSettings(let current) = app.run(.getWindowSettings) { settings = current }
    }

    private func save(_ next: WindowSettings) {
        app.run(.saveWindowSettings(next))
        load()
    }
}
