import SwiftUI
import DexterityEngine

/// The window under the menu bar icon.
struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Dexterity").font(.headline)
                Spacer()
                Toggle("Pause", isOn: Binding(
                    get: { model.status.paused },
                    set: { model.setPaused($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Label("Multitouch devices: \(model.status.trackpadDevices)", systemImage: "hand.point.up.left")
            Label(
                model.status.keyboardTapActive ? "Keyboard: active" : "Keyboard: needs Accessibility",
                systemImage: "keyboard"
            )
            if !model.status.accessibilityGranted {
                Button("Grant Accessibility…") { Permissions.requestAccessibility() }
            }

            Divider()

            Text("Last gesture").font(.caption).foregroundStyle(.secondary)
            Text(model.status.lastEvent)
                .font(.system(.body, design: .monospaced))
                .lineLimit(2)

            if let error = model.status.configError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if !model.status.unreadableRules.isEmpty {
                // Leads to the rules that could not be read in the Rules window (#26).
                Button("Could not read \(model.status.unreadableRules.count) rule(s); they are off and kept in the file. Show…") {
                    model.editor.selectFirstUnreadable()
                    openRules()
                }
                .buttonStyle(.link)
                .font(.caption).foregroundStyle(.orange)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .help(model.status.unreadableRules.joined(separator: "\n"))
            }
            Button(model.status.crashReportPending
                   ? "Dexterity quit unexpectedly last time. See the report…"
                   : "Report a Problem…") { openProblemReport() }
                .buttonStyle(.link)
                .font(.caption)
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }

            Divider()

            UpdatesMenuRow()

            HStack {
                Button("Rules…") { openRules() }
                SettingsLink { Text("Settings…") }
                Button(model.status.recordingTouches ? "Stop recording" : "Record touches") {
                    model.toggleRecording()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private func openRules() {
        openWindow(id: RulesWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openProblemReport() {
        model.problemReport.present(byUser: true) { openWindow(id: ProblemReportWindow.id) }
    }
}
