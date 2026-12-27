import SwiftUI
import DexterityCore
import DexterityEngine

/// The window under the menu bar icon.
struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: "Dexterity").font(.headline)
                Spacer()
                Toggle("Pause", isOn: Binding(
                    get: { model.status.paused },
                    set: { model.setPaused($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            if model.status.rulesHeldByGestureCheck == true {
                // Pause is off, yet no rule runs (#79): say why, or a check left open looks like a dead app.
                Label {
                    Text("The gesture check is running: your rules are off until it ends or its window closes.",
                         comment: "Menu: shown while the gesture check in the Touch Visualizer holds the user's rules back.")
                } icon: {
                    Image(systemName: "hand.raised.slash")
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }

            Label("Multitouch devices: \(model.status.trackpadDevices)", systemImage: "hand.point.up.left")
            Label {
                (model.status.keyboardTapActive
                    ? Text("Keyboard: active")
                    : Text("Keyboard: needs “\(AccessibilityPane.current.name)”",
                           comment: "In the menu: the keyboard module needs the permission. The value is the name of the pane in System Settings → Privacy & Security."))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "keyboard")
            }
            if let problem = model.status.keyRemapProblem {
                // Key remaps that another app already maps, or a mapping that cannot be read (#67).
                WarningLabel(problem)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.status.accessibilityGranted {
                Button(String(localized: "Allow Access…", comment: "Button: asks macOS for the permission Dexterity needs, and shows how to give it.")) {
                    model.access.allow { openWindow(id: AccessWindow.id) }
                }
            }
            if (model.status.variablesOn ?? 0) > 0 {
                // A mode that is on is always visible, and always has a way out with the mouse (#108, ADR-0053).
                ActiveVariablesSection()
            }
            if model.status.keepAwake != nil {
                Divider()
                KeepAwakeMenuSection(model: model.keepAwake, apps: model.editor.apps)
            }

            Divider()

            Text("Last gesture").font(.caption).foregroundStyle(.secondary)
            Text(model.status.lastEvent)
                .font(.system(.body, design: .monospaced))
                .lineLimit(2)

            if let error = model.status.configError {
                WarningLabel.failure(error).font(.caption)
            }
            if !model.status.unreadableRules.isEmpty {
                // Leads to the rules that could not be read in the Rules window (#26).
                Button {
                    model.editor.selectFirstUnreadable()
                    openRules()
                } label: {
                    WarningLabel {
                        Text("Could not read \(model.status.unreadableRules.count) rules; they are off and kept in the file. Show…")
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .help(model.status.unreadableRules.joined(separator: "\n"))
            }
            if model.status.waitingRules > 0 {
                // Leads to the list of rules that wait for approval (ADR-0034). Never a pop-up of its own.
                Button {
                    model.editor.selectWaitingList()
                    openRules()
                } label: {
                    WarningLabel(symbol: "hand.raised.fill") {
                        Text("\(model.status.waitingRules) rules wait for your approval before they can run. Review…",
                             comment: "Link in the menu when rules wait for the user's approval (they were added or changed outside Dexterity). Opens the list. Plural.")
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            if (model.status.waitingSnippets ?? 0) > 0 {
                // By number only: the texts are shown in the Snippets window (ADR-0054 point 8).
                Button {
                    model.snippets.request(.waiting)
                    openSnippets()
                } label: {
                    WarningLabel(symbol: "hand.raised.fill") {
                        Text("\(model.status.waitingSnippets ?? 0) snippets wait for your approval. Review…",
                             comment: "Link in the menu when snippets wait for the user's approval (they were added or changed outside Dexterity). Opens the list. Plural.")
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                openKeyboard()
            } label: {
                Text("Keyboard…", comment: "Opens the Keyboard window, where a key is chosen on a drawn keyboard and given something to do.")
            }
            .buttonStyle(.link)
            .font(.caption)
            Button {
                model.cleaning.start()
            } label: {
                Text("Lock Keyboard for Cleaning", comment: "Menu item and button: locks the keyboard for a while, so it can be wiped.")
            }
            .buttonStyle(.link)
            .font(.caption)
            Button("Snippets…") { openSnippets() }
                .buttonStyle(.link)
                .font(.caption)
            Button {
                openShortcuts()
            } label: {
                Text("Keyboard Shortcuts…", comment: "Opens the Shortcuts window: every keyboard shortcut of Dexterity and macOS in one list.")
            }
            .buttonStyle(.link)
            .font(.caption)
            Button("Touch Visualizer…") { openTouchVisualizer() }
                .buttonStyle(.link)
                .font(.caption)
                .help(Text("See your fingers and what Dexterity recognizes, or why a gesture did not work", comment: "Help tag of the Touch Visualizer link in the menu."))
            Button {
                openProblemReport()
            } label: {
                model.status.crashReportPending
                    ? Text("Dexterity quit unexpectedly last time. See the report…")
                    : Text("Report a Problem…")
            }
                .buttonStyle(.link)
                .font(.caption)
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            UpdatesMenuRow()

            // One row when the buttons fit (English); two rows in longer languages, never cut off (#41).
            ViewThatFits(in: .horizontal) {
                HStack {
                    rulesAndSettingsButtons
                    recordButton
                    Spacer()
                    quitButton
                }
                VStack(alignment: .leading) {
                    HStack {
                        rulesAndSettingsButtons
                        Spacer()
                        quitButton
                    }
                    recordButton
                }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    @ViewBuilder private var rulesAndSettingsButtons: some View {
        Button("Rules…") { openRules() }
        SettingsLink { Text("Settings…") }
    }

    private var recordButton: some View {
        Button {
            model.toggleRecording()
        } label: {
            model.status.recordingTouches ? Text("Stop recording") : Text("Record touches")
        }
    }

    private var quitButton: some View {
        Button("Quit") { NSApp.terminate(nil) }
    }

    private func openRules() {
        openWindow(id: RulesWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openKeyboard() {
        openWindow(id: KeyboardWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openSnippets() {
        openWindow(id: SnippetsWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openShortcuts() {
        openWindow(id: ShortcutsWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openTouchVisualizer() {
        openWindow(id: TouchVisualizerWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openProblemReport() {
        model.problemReport.present(byUser: true) { openWindow(id: ProblemReportWindow.id) }
    }
}


/// The variables that are not off, with Turn All Off (#108, ADR-0053 point 8): a mode the user forgot is a keyboard that behaves
/// strangely with no visible reason, so it is listed here for as long as it lasts. Names and values come from the rules file, so they
/// are shown through `VisibleText`, and they are never logged or kept.
private struct ActiveVariablesSection: View {
    @EnvironmentObject var model: AppModel
    @State private var active: [ActiveVariable] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text("Modes that are on", comment: "Menu: heading above the variables (named switches of rules, such as “navigation”) that are not off.")
            } icon: {
                Image(systemName: "switch.2")
            }
            .font(.caption).foregroundStyle(.secondary)
            ForEach(active, id: \.name) { variable in
                HStack(spacing: 4) {
                    Text(verbatim: VisibleText.make(variable.name).text)
                    if variable.value != VariableRules.on {
                        Text(verbatim: "= " + VisibleText.make(variable.value).text).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
            }
            Button("Turn All Off") {
                _ = model.run(.turnAllVariablesOff, quiet: true)
                reload()
            }
            .help(Text("Set every variable of your rules back to off", comment: "Help tag of Turn All Off in the menu."))
        }
        .onAppear(perform: reload)
        .onChange(of: model.status.variablesRevision) { _, _ in reload() }
        .onChange(of: model.status.variablesOn) { _, _ in reload() }
    }

    private func reload() {
        if case .variables(let list) = model.run(.getVariables, quiet: true) { active = list }
    }
}
