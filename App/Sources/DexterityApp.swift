import SwiftUI

@main
struct DexterityApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var updater = UpdaterModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(model)
                .environmentObject(updater)
        } label: {
            Image(systemName: model.status.paused ? "hand.raised.slash" : "hand.tap")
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

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updater)
        }
    }
}
