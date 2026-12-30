import DexterityCore
import Foundation

/// The mouse (ADR-0067). Off by default. It holds no tap itself: the engine keeps one while it runs and a setting
/// changes something.
final class MouseModule: DexterityModule {
    static let moduleID = "mouse"

    let id = MouseModule.moduleID
    var title: String { Loc.string("Mouse", comment: "The name of the feature about a mouse: its module in the Overview and its section.") }
    let requiredPermissions: [Permission] = [.accessibility]
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false
    var actionHandlers: [ActionHandler] { [] }

    func start(context: ModuleContext) -> Bool {
        isRunning = true
        return true
    }

    func stop() {
        isRunning = false
    }

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {}
}
