import SwiftUI
import DexterityCore

/// The section Mouse (ADR-0067).
struct MouseSectionView: View {
    @ObservedObject var app: AppModel
    @State private var scroll = ScrollSettings()
    @State private var showPicker = false

    private var enabled: Bool { app.modules.first { $0.id == "mouse" }?.enabled ?? false }

    var body: some View {
        VStack(spacing: 0) {
            SectionHead(title: MainSection.mouse.title)
            SectionMessage()
            Form {
                Section {
                    Toggle(isOn: Binding(get: { enabled }, set: { app.run(.setModuleEnabled(moduleID: "mouse", enabled: $0)) })) {
                        Text("Change what the mouse does", comment: "Section Mouse: the switch of the whole feature.")
                    }
                }
                Section {
                    Text("Make a rule in Rules and choose “A mouse button” as its trigger: click, double click, hold, or hold and move. “A screen corner or edge” works too.",
                         comment: "Section Mouse: where the buttons are set up.")
                } header: {
                    Text("Buttons", comment: "Section Mouse: heading of the part about the mouse's buttons.")
                }
                Section {
                    Toggle(isOn: Binding(get: { scroll.reversed }, set: { value in change { $0.reversed = value } })) {
                        Text("Turn the wheel’s direction round", comment: "Section Mouse: switch.")
                        Text("For the mouse only: the trackpad stays as it is.", comment: "Section Mouse: under the switch.")
                    }
                    Toggle(isOn: Binding(get: { scroll.smooth }, set: { value in change { $0.smooth = value } })) {
                        Text("Smooth scrolling", comment: "Section Mouse: switch.")
                        Text("The page glides instead of jumping from step to step.", comment: "Section Mouse: under “Smooth scrolling”.")
                    }
                    Picker(selection: Binding(get: { scroll.step }, set: { value in change { $0.step = value } })) {
                        ForEach(ScrollSettings.steps, id: \.self) { Text(verbatim: "\($0.formatted())×").tag($0) }
                    } label: {
                        Text("How far one step goes", comment: "Section Mouse: picker of the scrolling distance.")
                    }
                } header: {
                    Text("Wheel", comment: "Section Mouse: heading of the scrolling settings.")
                }
                Section {
                    key(Text("Faster", comment: "Section Mouse: picker of the key held to scroll faster."), \.fasterKey)
                    key(Text("Slower", comment: "Section Mouse: picker of the key held to scroll slower."), \.slowerKey)
                    key(Text("Sideways", comment: "Section Mouse: picker of the key held to scroll horizontally."), \.sidewaysKey)
                    key(Text("Zoom", comment: "Section Mouse: picker of the key held to zoom with the wheel."), \.zoomKey)
                } header: {
                    Text("With a key held", comment: "Section Mouse: heading of the keys that change what the wheel does.")
                } footer: {
                    Text("Hold one of these keys and turn the wheel. Zoom presses ⌘+ and ⌘−.", comment: "Section Mouse: how the keys work.")
                        .lookNote()
                }
                Section {
                    ForEach(scroll.excludedApps, id: \.self) { bundleID in
                        HStack {
                            AppLabel(bundleID: bundleID)
                            Spacer()
                            Button {
                                change { $0.excludedApps.removeAll { $0 == bundleID } }
                            } label: {
                                Label("Remove \(app.editor.apps.catalog.displayName(for: bundleID))", systemImage: "minus.circle")
                                    .labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove")
                        }
                    }
                    Button("Add App…") { showPicker = true }
                        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                            AppPicker(excluding: Set(scroll.excludedApps)) { bundleID in
                                change { $0.excludedApps.append(bundleID) }
                                showPicker = false
                            }
                            .environmentObject(app.editor.apps)
                        }
                } header: {
                    Text("Leave the wheel alone in these apps", comment: "Section Mouse: heading of a list of apps.")
                }
            }
            .lookForm()
            .environmentObject(app.editor.apps)
        }
        .tint(Look.accentFill)
        .onAppear {
            load()
            app.editor.apps.scan(extraBundleIDs: scroll.excludedApps)
        }
    }

    private func key(_ label: Text, _ path: WritableKeyPath<ScrollSettings, KeyModifier?>) -> some View {
        Picker(selection: Binding(get: { scroll[keyPath: path] }, set: { value in change { $0[keyPath: path] = value } })) {
            Text("None", comment: "Section Mouse: no key is chosen.").tag(KeyModifier?.none)
            Text(verbatim: "⌃ Control").tag(KeyModifier?.some(.ctrl))
            Text(verbatim: "⌥ Option").tag(KeyModifier?.some(.opt))
            Text(verbatim: "⇧ Shift").tag(KeyModifier?.some(.shift))
            Text(verbatim: "⌘ Command").tag(KeyModifier?.some(.cmd))
        } label: {
            label
        }
    }

    private func change(_ edit: (inout ScrollSettings) -> Void) {
        var next = scroll
        edit(&next)
        app.run(.saveScrollSettings(next))
        load()
    }

    private func load() {
        if case .scrollSettings(let current) = app.run(.getScrollSettings) { scroll = current }
    }
}
