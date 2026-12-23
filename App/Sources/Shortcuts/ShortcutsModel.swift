import AppKit
import Combine
import DexterityCore

/// The state of the Shortcuts window (#113): the rows the engine made (`listShortcuts`), the search and the filter. Read when
/// the window opens or comes to the front and when the rules change; nothing polls, and a closed window holds nothing. The
/// rows are the user's rule names and settings: never logged or stored.
final class ShortcutsModel: ObservableObject {
    @Published private(set) var rows: [ShortcutRow] = []
    @Published var query = ""
    @Published var filter = ShortcutFilter.all

    private unowned let app: AppModel
    private var isOpen = false
    private var subscriptions: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
    }

    func open() {
        isOpen = true
        subscriptions = []
        // The engine holds the new state by the time the app's copy is published.
        app.$rules.dropFirst().removeDuplicates()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        app.$waitingRules.dropFirst().removeDuplicates()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        refresh()
    }

    func close() {
        isOpen = false
        subscriptions = []
        rows = []
        query = ""
        filter = .all
    }

    /// Reads the list again, with macOS's settings as they are now.
    func refresh() {
        // Not through `run`: it would publish the rules again and be asked from inside.
        guard isOpen, case .shortcuts(let fresh) = app.engine.execute(.listShortcuts, from: .ui), fresh != rows else { return }
        rows = fresh
    }

    func shown(appName: (String) -> String) -> [ShortcutRow] {
        ShortcutSheet.filtered(rows, by: filter, query: query, appName: appName)
    }

    /// Selects the rule in the Rules window; the view opens the window.
    func select(rule id: UUID) {
        app.editor.selection = id
    }

    /// Opens System Settings → Keyboard. Nothing is changed by Dexterity.
    func openKeyboardSettings() {
        app.editor.openSystemSettings(.keyboard)
    }
}
