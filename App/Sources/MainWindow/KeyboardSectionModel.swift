import Combine
import DexterityCore

/// The section Keyboard (#180, ADR-0064): the chosen page, and what is read while it is on screen. It is open exactly while the
/// section is chosen and the main window is open (`MainWindowModel` says so), and only then is the model of the page Keys.
final class KeyboardSectionModel: ObservableObject {
    /// Remembered while the app runs.
    @Published private(set) var page = KeyboardPage.keys
    private(set) var isOpen = false
    /// The apps of the settings pages' lists and pickers.
    let apps = InstalledApps()

    /// The page whose models are read, each time they are: for the checks.
    var onRead: ((KeyboardPage) -> Void)?

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        if open {
            app.keyboard.open()
            show(opening: true)
        } else {
            app.keyboard.close()
        }
    }

    /// Leaving the page Keys ends what only it may record or ask.
    func choose(_ next: KeyboardPage) {
        guard next != page else { return }
        if page == .keys { app.keyboard.endEditing() }
        page = next
        if isOpen { show() }
    }

    /// The window came to the front, or back from another app: what the page shows may have changed meanwhile.
    func cameToFront() {
        guard isOpen else { return }
        onRead?(page)
        if page == .keys { app.keyboard.refresh() } else { load() }
    }

    /// The page came on screen. `opening`: the model of the page Keys has just read.
    private func show(opening: Bool = false) {
        onRead?(page)
        if page == .keys {
            if !opening { app.keyboard.refresh() }
            // Installed apps, system gestures and layouts, for the actions of a key.
            app.keyboard.editor.screenShown()
            return
        }
        load()
        let listed: [String]
        switch page {
        case .hyper: listed = app.hyperSuper.settings.super.ordinaryApps
        case .layouts: listed = app.layoutSettings.settings.apps.map(\.app)
        case .protection: listed = app.quitProtection.settings.apps
        case .keys, .timing: return
        }
        apps.scan(extraBundleIDs: listed)
    }

    /// Reads the models of a settings page.
    private func load() {
        switch page {
        case .keys:
            break
        case .hyper:
            app.hyperSuper.open()
            app.layers.open()
        case .timing:
            app.keyPresses.open()
            app.layers.open()
        case .layouts:
            app.layoutSettings.load()
        case .protection:
            app.quitProtection.open()
            app.cleaning.open()
        }
    }
}
