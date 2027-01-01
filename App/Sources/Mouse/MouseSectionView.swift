import SwiftUI
import DexterityCore

/// The section Mouse (ADR-0067).
struct MouseSectionView: View {
    @ObservedObject var app: AppModel
    @State private var scroll = ScrollSettings()
    @State private var showPicker = false
    @State private var pointer = PointerSettings()
    /// The slider's place while it is dragged.
    @State private var speed = 1.0
    @State private var mice: Int?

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
                    Toggle(isOn: Binding(get: { pointer.speed != nil }, set: { on in changePointer { $0.speed = on ? speed : nil } })) {
                        Text("Set the tracking speed", comment: "Section Mouse: switch over the slider of the pointer's speed.")
                    }
                    if pointer.speed != nil {
                        Slider(value: $speed, in: PointerSettings.speeds) {
                            Text("Tracking speed", comment: "Section Mouse: slider of the pointer's speed (macOS's own term).")
                        } minimumValueLabel: {
                            Text("Slow", comment: "Section Mouse: left end of the speed slider.")
                        } maximumValueLabel: {
                            Text("Fast", comment: "Section Mouse: right end of the speed slider.")
                        } onEditingChanged: { editing in
                            if !editing { changePointer { $0.speed = speed } }
                        }
                    }
                    Toggle(isOn: Binding(get: { pointer.withoutAcceleration }, set: { value in changePointer { $0.withoutAcceleration = value } })) {
                        Text("No pointer acceleration", comment: "Section Mouse: switch.")
                        Text("The pointer goes as far as the hand does, however fast it moves.", comment: "Section Mouse: under “No pointer acceleration”.")
                    }
                    if enabled, pointer.changesSomething, mice == 0 {
                        Text("No mouse could be changed. Connect one, or it does not let macOS read its speed.", comment: "Section Mouse: shown when the pointer settings reached no mouse.")
                            .lookNote()
                    }
                } header: {
                    Text("Pointer", comment: "Section Mouse: heading of the pointer's speed settings.")
                } footer: {
                    Text("For every mouse; trackpads stay as they are. What a mouse had comes back when you switch this off or quit Dexterity.", comment: "Section Mouse: under the pointer settings.")
                        .lookNote()
                }
                Section {
                    Picker(selection: Binding(get: { pointer.edgeRest }, set: { value in changePointer { $0.edgeRest = value } })) {
                        ForEach(PointerSettings.edgeRests, id: \.self) { seconds in
                            Text(verbatim: Measurement(value: seconds, unit: UnitDuration.seconds).formatted(.measurement(width: .narrow).locale(Loc.locale))).tag(seconds)
                        }
                    } label: {
                        Text("Corner and edge delay", comment: "Section Mouse: how long the pointer rests in a screen corner before its rule runs.")
                    }
                } footer: {
                    Text("For rules that start when the pointer rests in a corner or at an edge of the screen.", comment: "Section Mouse: under “Corner and edge delay”.")
                        .lookNote()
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
                        .scaledPopover(isPresented: $showPicker, arrowEdge: .bottom) {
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
        // The mice are asked off the main thread: their number is known a moment after a change.
        .task(id: PointerQuestion(settings: pointer, enabled: enabled)) {
            try? await Task.sleep(for: .seconds(1.5))
            if case .pointerSettings(_, let count) = app.run(.getPointerSettings) { mice = count }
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

    private func changePointer(_ edit: (inout PointerSettings) -> Void) {
        var next = pointer
        edit(&next)
        app.run(.savePointerSettings(next))
        load()
    }

    private func load() {
        if case .scrollSettings(let current) = app.run(.getScrollSettings) { scroll = current }
        if case .pointerSettings(let current, let count) = app.run(.getPointerSettings) {
            pointer = current
            speed = current.speed ?? speed
            mice = count
        }
    }

    private struct PointerQuestion: Equatable {
        var settings: PointerSettings
        var enabled: Bool
    }
}
