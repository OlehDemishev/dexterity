import DexterityCore

/// The module "Quick actions" (#172, ADR-0062 point 6): switched on, the menu has its card. Nothing else: the actions are there
/// for rules whether it is on or not, and it holds no hook, timer or thread. Off until the user switches it on.
final class QuickActionsModule: DexterityModule {
    static let moduleID = "quickactions"

    let id = QuickActionsModule.moduleID
    var title: String { Loc.string("Quick actions", comment: "The name of the feature with buttons for Dark Mode, locking the screen, turning the display off, ejecting disks and emptying the Trash: the module in the Overview and the card in the menu.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    func start(context: ModuleContext) -> Bool {
        isRunning = true
        return true
    }

    func stop() {
        isRunning = false
    }
}
