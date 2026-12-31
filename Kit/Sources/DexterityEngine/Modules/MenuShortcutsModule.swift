import DexterityCore

/// The module "Menu shortcuts" (#113, ADR-0057): holding Command, or the action, shows the shortcuts of the front app's menus.
/// Off until the user switches it on; stopped, it observes and reads nothing. Main thread. It only looks: no key is held back,
/// swallowed or posted, and no menu item is pressed. Titles, app names and keys are never logged, stored or reported.
final class MenuShortcutsModule: DexterityModule {
    static let moduleID = "menushortcuts"

    let id = MenuShortcutsModule.moduleID
    var title: String { Loc.string("Menu shortcuts", comment: "Module name: a panel with the keyboard shortcuts that are in the menus of the app in front.") }
    let requiredPermissions: [Permission] = [.accessibility]
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    let controller: MenuShortcutsController

    init(system: MenuShortcutsSystem = MenuShortcutsSystem()) {
        controller = MenuShortcutsController(system: system)
    }

    func start(context: ModuleContext) -> Bool {
        guard let host = context.menuShortcuts else { return false }
        controller.host = host
        controller.start(MenuShortcutsSettings(settings: context.settings))
        isRunning = true
        host.observe(controller)
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        controller.host.observe(nil)
        controller.stop()
    }

    /// The settings were saved, or the file changed.
    func update(_ settings: ModuleSettings) {
        guard isRunning else { return }
        controller.change(MenuShortcutsSettings(settings: settings))
    }
}
