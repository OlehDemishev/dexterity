import Combine
import DexterityCore

/// The section Keyboard (#180, ADR-0064): the chosen page, and what is read while it is on screen. It is open exactly while the
/// section is chosen and the main window is open (`MainWindowModel` says so); the model of the page Keys only with that page.
final class KeyboardSectionModel: ObservableObject {
    /// Remembered while the app runs.
    @Published private(set) var page = KeyboardPage.keys
    private(set) var isOpen = false
    private var keysOpen = false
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
        followKeys()
        if open { show() }
    }

    /// The model of the page Keys is open exactly while that page is on screen. Closing it ends what only it may record or ask.
    private func followKeys() {
        let wanted = isOpen && page == .keys
        guard wanted != keysOpen else { return }
        keysOpen = wanted
        if wanted { app.keyboard.open() } else { app.keyboard.close() }
    }

    func choose(_ next: KeyboardPage) {
        guard next != page else { return }
        page = next
        followKeys()
        if isOpen { show() }
    }

    /// The window came to the front, or back from another app: what the page shows may have changed meanwhile.
    func cameToFront() {
        guard isOpen else { return }
        onRead?(page)
        if page == .keys { app.keyboard.refresh() } else { load() }
    }

    /// The page came on screen.
    private func show() {
        onRead?(page)
        if page == .keys {
            // Its model has just been opened and read. Installed apps, system gestures and layouts, for the actions of a key.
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
