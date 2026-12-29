import DexterityCore
import Foundation

/// What the module "Keyboard layouts" uses from the engine. Main thread.
struct LayoutsHost {
    var layouts: () -> [KeyboardLayoutInfo] = { [] }
    var current: () -> String? = { nil }
    /// Switches to a layout that is switched on; says nothing on screen.
    var select: (_ id: String) -> Void = { _ in }
    /// Hands every change of the selected layout to `changed` (nil: stop). The one observer of the input source (`LayoutSwitcher`).
    var follow: (_ changed: ((String) -> Void)?) -> Void = { _ in }
    var frontApp: () -> String? = { nil }
    /// Fail open (ADR-0055 point 7): not paused, not asleep, no Secure Input, not one of Dexterity's own windows or an excluded app
    /// in front, not quitting.
    var maySwitch: (_ app: String) -> Bool = { _ in false }
    /// Whether the label may be shown at all: not paused, not asleep, not quitting, not in an excluded app.
    var mayShowLabel: () -> Bool = { false }
    /// Whether the text cursor may be asked for: Accessibility is granted, no Secure Input (a password field), nothing of Dexterity's
    /// takes the keys.
    var mayAskCaret: () -> Bool = { false }
    var label: (LayoutLabelState) -> Void = { _ in }
}

/// The module "Keyboard layouts" (#110, ADR-0055 points 5 to 9): a layout per app and the label after a change. Off until the user
/// switches it on; stopped, it observes nothing and remembers nothing. Main thread only. Which layouts are used, for which apps and
/// when is never logged, stored or reported.
final class LayoutsModule: DexterityModule {
    static let moduleID = "layouts"

    let id = LayoutsModule.moduleID
    var title: String { Loc.string("Keyboard layouts", comment: "Module name, in a tile of the Overview: a keyboard layout (input source) per app, and a label that shows the layout after a change.") }
    let requiredPermissions: [Permission] = []
    var enabledByDefault: Bool { false }
    private(set) var isRunning = false

    private let caret: CaretReading
    private var host: LayoutsHost?
    private var settings = LayoutModuleSettings()
    /// The app in front as last told.
    private var app: String?
    /// The last layout of each app, in memory only.
    private(set) var remembered: [String: String] = [:]
    /// A switch asked for that was not seen yet: leaving the app meanwhile must not remember what it had before.
    private var requested: (app: String, before: String)?
    /// Numbers the labels, so that only the newest one is shown.
    private var labels = 0

    init(caret: CaretReading = NoCaretReader()) {
        self.caret = caret
    }

    func start(context: ModuleContext) -> Bool {
        guard let host = context.layouts else { return false }
        self.host = host
        settings = LayoutModuleSettings(settings: context.settings)
        isRunning = true
        // The app in front now is not switched: it did not come to the front.
        app = host.frontApp()
        host.follow { [weak self] id in self?.changed(id) }
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        host?.follow(nil)
        dropLabel()
        remembered = [:]
        requested = nil
        app = nil
        host = nil
    }

    /// The settings were saved, or the file changed.
    func update(_ moduleSettings: ModuleSettings) {
        guard isRunning else { return }
        let next = LayoutModuleSettings(settings: moduleSettings)
        guard next != settings else { return }
        if !next.remember { remembered = [:] }
        if next.labelPlace != settings.labelPlace { dropLabel() }
        settings = next
    }

    /// Another app came to the front. Its layout is applied here, once: a switch by hand then stays until it comes to the front
    /// again. What the app being left has is read now, so it does not matter when macOS tells of a change.
    func appCameToFront(_ new: String?) {
        guard isRunning, let host, new != app else { return }
        let left = app
        app = new
        // A label still waiting for the text cursor belongs to the app that was left. One on screen stays its time: a rule may
        // have switched the layout and then brought an app to the front.
        labels += 1
        caret.cancel()
        if settings.remember, let left, host.maySwitch(left), let now = host.current(),
           !(requested.map { $0.app == left && $0.before == now } ?? false) {
            remembered[left] = now
        }
        requested = nil
        guard let new, host.maySwitch(new),
              let wanted = settings.layout(for: new, remembered: remembered, available: Set(host.layouts().map(\.id)))
        else { return }
        let before = host.current()
        // Also when it is selected already: it takes the place of a switch still under way.
        host.select(wanted)
        // Not shown yet: what is selected now is not this app's own choice.
        if let before, before != wanted, host.current() == before { requested = (new, before) }
    }

    /// Pause or sleep: the label goes, and no answer still to come shows one.
    func hold() {
        dropLabel()
    }

    private func dropLabel() {
        labels += 1
        caret.cancel()
        host?.label(.closed)
    }

    /// The selected layout is `id` now, whoever chose it.
    private func changed(_ id: String) {
        guard isRunning, let host else { return }
        requested = nil
        labels += 1
        caret.cancel()
        guard settings.labelPlace != .off, host.mayShowLabel(),
              let layout = host.layouts().first(where: { $0.id == id }) else { return host.label(.closed) }
        let number = labels
        let label = LayoutLabel(text: layout.shortName, place: settings.labelPlace, seconds: settings.labelSeconds)
        guard settings.labelPlace == .textCursor, host.mayAskCaret() else { return host.label(.show(label)) }
        caret.read { [weak self] answer in
            guard let self, self.isRunning, self.labels == number, let host = self.host, host.mayShowLabel() else { return }
            var placed = label
            placed.caret = answer.caret
            placed.field = answer.field
            host.label(.show(placed))
        }
    }
}
