import SwiftUI

@main
struct DexterityApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(model)
        } label: {
            MenuBarIcon(model: model)
        }
        .menuBarExtraStyle(.window)

        // The rule editor (#6). A SwiftUI scene, not a hand-made NSWindow (#17).
        Window("Rules", id: RulesWindow.id) {
            RulesWindow()
                .environmentObject(model)
                .environmentObject(model.editor)
                .environmentObject(model.editor.apps)
        }
        .defaultSize(width: 920, height: 620)

        // Report a Problem (#10): from the menu, or once after a crash.
        Window("Report a Problem", id: ProblemReportWindow.id) {
            ProblemReportWindow()
                .environmentObject(model.problemReport)
        }
        .defaultSize(width: 560, height: 620)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

/// The menu bar icon. Always on screen, so it is also where a crash from the previous run opens the
/// report window (#10): once, without activating the app, so it never takes the keyboard from the app
/// the user is typing in. The menu shows the same report until it has been seen.
private struct MenuBarIcon: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.status.paused ? "hand.raised.slash" : "hand.tap")
            // `initial`: a crash already pending when the icon appears is not missed.
            .onChange(of: model.status.crashReportPending, initial: true) {
                guard model.status.crashReportPending else { return }
                if model.problemReport.isWindowOpen {
                    // The user is writing a report: show the crash in it too.
                    model.problemReport.refresh()
                } else {
                    model.problemReport.openedByUser = false
                    openWindow(id: ProblemReportWindow.id)
                }
            }
    }
}
