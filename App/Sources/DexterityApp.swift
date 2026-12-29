import SwiftUI
import DexterityCore

@main
struct DexterityApp: App {
    // Every scene formats numbers and lists in the app's language (`Loc.locale`), not the system's: on an
    // Italian Mac Dexterity runs in English and must not write "0,25" or "A e B" into English text.
    @StateObject private var model = AppModel(notifications: UserNotificationSender())
    @StateObject private var updater = UpdaterModel()
    @StateObject private var language = LanguageModel()
    /// Applies the chosen appearance as it is made (#180).
    @StateObject private var appearance = AppearanceModel()

    init() {
        #if DEXTERITY_KEYCHAIN_PROBE
        KeychainProbe.runIfRequested()  // ADR-0034 proof builds only; exits before the model is made
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(model)
                .environmentObject(updater)
                .environment(\.locale, Loc.locale)
        } label: {
            MenuBarIcon(model: model, mac: model.macLoad)
        }
        .menuBarExtraStyle(.window)

        // The main window (#180, ADR-0064): the sidebar, the Overview and the rule editor (#6). A SwiftUI scene, not a hand-made NSWindow (#17).
        Window(Text(verbatim: "Dexterity"), id: MainWindow.id) {
            MainWindow(window: model.mainWindow)
                .environmentObject(model)
                .environmentObject(model.editor)
                .environmentObject(model.editor.apps)
                .environmentObject(updater)
                .environment(\.locale, Loc.locale)
        }
        .defaultSize(width: 1230, height: 720)
        // The sidebar goes up to the top, under the traffic lights (#180).
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)

        // The keyboard (#149): from the menu and the Rules window.
        Window("Keyboard", id: KeyboardWindow.id) {
            KeyboardWindow()
                .environmentObject(model)
                .environmentObject(model.keyboard)
                .environmentObject(model.keyboard.editor)
                .environmentObject(model.keyboard.editor.apps)
                .environment(\.locale, Loc.locale)
        }
        .defaultSize(width: 820, height: 940)

        // Snippets (#109): from the menu and the Rules window.
        Window("Snippets", id: SnippetsWindow.id) {
            SnippetsWindow()
                .environmentObject(model)
                .environmentObject(model.snippets)
                .environmentObject(model.snippetImport)
                .environmentObject(model.editor.apps)
                .environment(\.locale, Loc.locale)
        }
        .defaultSize(width: 860, height: 620)

        // Every keyboard shortcut (#113): from the menu and the Rules window.
        Window("Keyboard Shortcuts", id: ShortcutsWindow.id) {
            ShortcutsWindow()
                .environmentObject(model)
                .environmentObject(model.shortcuts)
                .environmentObject(model.editor.apps)
                .environment(\.locale, Loc.locale)
        }
        .defaultSize(width: 760, height: 620)

        // Report a Problem (#10): from the menu, or once after a crash.
        Window("Report a Problem", id: ProblemReportWindow.id) {
            ProblemReportWindow()
                .environmentObject(model.problemReport)
                .environment(\.locale, Loc.locale)
        }
        .defaultSize(width: 560, height: 620)
        .windowResizability(.contentMinSize)

        // Allowing Dexterity on macOS 27.3 and later (#156): at launch while access is missing, and from "Allow Access…".
        Window("Allow Access", id: AccessWindow.id) {
            AccessWindow()
                .environmentObject(model)
                .environment(\.locale, Loc.locale)
        }
        .windowResizability(.contentSize)

        // The Touch Visualizer (#54): from the menu and Settings → Gestures. Reads touches only while open.
        Window("Touch Visualizer", id: TouchVisualizerWindow.id) {
            TouchVisualizerWindow()
                .environmentObject(model)
                .environmentObject(model.touchVisualizer)
                .environment(\.locale, Loc.locale)
        }
        .defaultSize(width: 820, height: 620)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updater)
                .environmentObject(language)
                .environmentObject(appearance)
                .environment(\.locale, Loc.locale)
        }
    }
}

/// The menu bar icon. Always on screen, so it is also where a crash from the previous run opens the
/// report window (#10): once, without activating the app, so it never takes the keyboard from the app
/// the user is typing in. The menu shows the same report until it has been seen.
private struct MenuBarIcon: View {
    @ObservedObject var model: AppModel
    @ObservedObject var mac: MacLoadModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        icon
            // `initial`: a crash already pending when the icon appears is not missed.
            .onChange(of: model.status.crashReportPending, initial: true) {
                guard model.status.crashReportPending else { return }
                model.problemReport.present(byUser: false) { openWindow(id: ProblemReportWindow.id) }
            }
            .onChange(of: model.status.accessibility, initial: true) {
                model.access.presentAtLaunch { openWindow(id: AccessWindow.id) }
            }
    }

    private var icon: Image {
        let symbol = model.status.paused || model.status.rulesHeldByGestureCheck == true ? "hand.raised.slash" : "hand.tap"
        let awake = model.status.keepAwake?.holds == true
        // Numbers of "Mac load" (#172), only by choice.
        if let text = mac.menuBarText { return Image(nsImage: MenuBarGlyph.numbers(text, symbol: symbol, awake: awake)) }
        // A Mac held awake is marked (#172): without the mark it is exactly the symbol.
        guard awake else { return Image(systemName: symbol) }
        return Image(nsImage: MenuBarGlyph.keepingAwake(symbol: symbol))
    }
}
