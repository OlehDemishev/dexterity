import DexterityCore

/// The section Keyboard (#180, ADR-0064): the chosen page, and what is read while it is on screen. The model of the page Keys is
/// open only with that page.
final class KeyboardSectionModel: SectionPages<KeyboardPage> {
    private var keysOpen = false
    /// The apps of the settings pages' lists and pickers.
    let apps = InstalledApps()

    /// The page whose models are read, each time they are: for the checks.
    var onRead: ((KeyboardPage) -> Void)?

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        super.init(page: .keys)
    }

    /// The model of the page Keys is open exactly while that page is on screen. Closing it ends what only it may record or ask.
    override func follow() {
        let wanted = isOpen && page == .keys
        guard wanted != keysOpen else { return }
        keysOpen = wanted
        if wanted { app.keyboard.open() } else { app.keyboard.close() }
    }

    override func cameBack() {
        onRead?(page)
        if page == .keys { app.keyboard.refresh() } else { load() }
    }

    override func show() {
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
        case .menus: listed = app.menuShortcuts.settings.exceptions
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
        case .menus:
            app.menuShortcuts.load()
        case .protection:
            app.quitProtection.open()
            app.cleaning.open()
        }
    }
}
