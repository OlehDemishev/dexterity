import SwiftUI
import DexterityCore
import DexterityEngine

/// What matters at this moment: Pause, what needs attention, modes, the last thing recognized, Keep Awake, quick actions; at the
/// foot Rules, Snippets and More.
struct NowSection: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            MenuHeader(title: MenuSection.now.title) { pauseButton }
            MenuScroll {
                if model.status.paused { pausedCard }
                NowAttention()
                if updater.updateWaiting { updateCard }
                if model.status.recordingTouches { recordingCard }
                if (model.status.variablesOn ?? 0) > 0 {
                    // A mode that is on is always visible, and always has a way out with the mouse (#108, ADR-0053).
                    ActiveVariablesCard()
                }
                lastCard
                if model.status.keepAwake != nil {
                    KeepAwakeCard(model: model.keepAwake, apps: model.editor.apps)
                }
                if MenuSection.moduleOn("keyboard", model.modules) {
                    MenuRow(symbol: "sparkles", action: { model.cleaning.start() }) {
                        Text("Lock Keyboard for Cleaning", comment: "Menu item and button: locks the keyboard for a while, so it can be wiped.")
                    }
                }
            }
            MenuFoot()
        }
    }

    private var pauseButton: some View {
        let paused = model.status.paused
        return Button {
            model.setPaused(!paused)
        } label: {
            Image(systemName: paused ? "play.fill" : "pause.fill")
                .foregroundStyle(paused ? Color.white : Color.primary)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(MenuButtonStyle(fill: paused ? MenuLook.accentFill : MenuLook.card, radius: 15, overFill: paused))
        .help(Text("Pause"))
        // VoiceOver reads a switch with its state.
        .accessibilityRepresentation {
            Toggle("Pause", isOn: Binding(get: { model.status.paused }, set: { model.setPaused($0) }))
        }
    }

    private var pausedCard: some View {
        HStack(spacing: 8) {
            Text("Paused: no rule runs.", comment: "Menu: shown while the user paused Dexterity.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                model.setPaused(false)
            } label: {
                Text("Resume", comment: "Menu: button that ends the pause.")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            .buttonStyle(MenuButtonStyle(fill: MenuLook.accentFill, overFill: true))
        }
        .menuCard()
    }

    private var updateCard: some View {
        MenuRow(symbol: "arrow.down.circle.fill", subtitle: Text("Update available"), action: { updater.checkForUpdates() }) {
            Text("Install Update…")
        }
        .disabled(!updater.canCheckForUpdates)
    }

    private var recordingCard: some View {
        // The button under the sentence: beside it, it is cut off in German and Russian.
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text("Touches are being recorded.", comment: "Menu: shown while finger positions are being recorded to a file.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "record.circle").foregroundStyle(.red).accessibilityHidden(true)
            }
            Button("Stop recording") { model.toggleRecording() }
        }
        .menuCard()
    }

    private var lastCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Last recognized", comment: "Caption in the menu above the last gesture or key that Dexterity recognized.")
                .font(MenuLook.small)
                .foregroundStyle(MenuLook.quiet)
            Text(model.status.lastEvent)
                .lineLimit(2)
        }
        .menuCard()
        .accessibilityElement(children: .combine)
    }
}

/// The variables that are not off, with Turn All Off (#108, ADR-0053 point 8): a mode the user forgot is a keyboard that behaves
/// strangely with no visible reason, so it is listed here for as long as it lasts. Names and values come from the rules file, so they
/// are shown through `VisibleText`, and they are never logged or kept.
private struct ActiveVariablesCard: View {
    @EnvironmentObject var model: AppModel
    @State private var active: [ActiveVariable] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text("Modes that are on", comment: "Menu: heading above the variables (named switches of rules, such as “navigation”) that are not off.")
            } icon: {
                Image(systemName: "switch.2")
            }
            .font(MenuLook.small).foregroundStyle(MenuLook.quiet)
            ForEach(active, id: \.name) { variable in
                HStack(spacing: 4) {
                    Text(verbatim: VisibleText.make(variable.name).text)
                    if variable.value != VariableRules.on {
                        Text(verbatim: "= " + VisibleText.make(variable.value).text).foregroundStyle(MenuLook.quiet)
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)
            }
            Button("Turn All Off") {
                _ = model.run(.turnAllVariablesOff, quiet: true)
                reload()
            }
            .help(Text("Set every variable of your rules back to off", comment: "Help tag of Turn All Off in the menu."))
        }
        .menuCard()
        .onAppear(perform: reload)
        .onChange(of: model.status.variablesRevision) { _, _ in reload() }
        .onChange(of: model.status.variablesOn) { _, _ in reload() }
    }

    private func reload() {
        if case .variables(let list) = model.run(.getVariables, quiet: true) { active = list }
    }
}

/// Rules, Snippets and More, outside of what scrolls.
private struct MenuFoot: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                link(Text("Rules…")) { openWindow.front(RulesWindow.id) }
                Spacer()
                link(Text("Snippets…")) { openWindow.front(SnippetsWindow.id) }
                Spacer()
                more
            }
            .padding(.horizontal, MenuLook.padding - 6)
            .padding(.vertical, 6)
        }
        // ⌘Q quits while the window is in front; a shortcut on an item of a closed menu would not.
        .background {
            Button("Quit Dexterity") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
                .focusable(false)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private func link(_ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title.foregroundStyle(MenuLook.accentText).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 4)
        }
        .buttonStyle(MenuButtonStyle())
    }

    private var more: some View {
        Menu {
            UpdatesMenuItems()
            Button {
                model.problemReport.present(byUser: true) { openWindow(id: ProblemReportWindow.id) }
            } label: {
                Text("Report a Problem…")
            }
            Divider()
            Button("Quit Dexterity") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        } label: {
            Text("More…", comment: "Menu: opens a small menu with updates, the problem report and Quit.")
                .foregroundStyle(MenuLook.accentText)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
        }
        .menuStyle(.button)
        .buttonStyle(MenuButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
