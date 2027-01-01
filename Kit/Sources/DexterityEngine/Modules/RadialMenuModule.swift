import DexterityCore

/// The radial menu's switch (roadmap step 6). It holds nothing: the menu opens only by a rule, through the engine.
final class RadialMenuModule: DexterityModule {
    static let moduleID = "radialmenu"

    let id = RadialMenuModule.moduleID
    var title: String { Loc.string("Radial menu", comment: "The name of the feature that shows some of the user's rules in a circle around the pointer.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    func start(context: ModuleContext) -> Bool {
        isRunning = true
        return true
    }

    func stop() { isRunning = false }
}
