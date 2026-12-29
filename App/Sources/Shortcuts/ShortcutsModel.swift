import AppKit
import Combine
import DexterityCore

/// The state of the section Keyboard Shortcuts (#113, #180): the rows the engine made (`listShortcuts`), the search and the filter.
/// Open exactly while the section is chosen and the main window is open (`MainWindowModel`); read on coming there, when the window
/// comes to the front and when the rules or snippets change. Nothing polls, and closed it holds nothing. The rows are the user's rule
/// names and settings: never logged or stored.
final class ShortcutsModel: ObservableObject {
    @Published private(set) var rows: [ShortcutRow] = [] {
        didSet {
            conflictCount = rows.reduce(0) { $0 + ($1.conflicts.isEmpty ? 0 : 1) }
            shownRows = nil
        }
    }
    @Published var query = "" {
        didSet { shownRows = nil }
    }
    @Published var filter = ShortcutFilter.all {
        didSet { shownRows = nil }
    }
    private(set) var conflictCount = 0
    private(set) var isOpen = false

    private unowned let app: AppModel
    /// The rules whose keys are one combination.
    private var combinations: Set<UUID> = []
    /// What `visible` made, until the rows, the search, the filter or the apps' names change.
    private var shownRows: [ShortcutRow]?
    private var subscriptions: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
    }

    func open() {
        isOpen = true
        subscriptions = []
        // The engine holds the new state by the time the app's copy is published; the app's copy itself is not yet the new one.
        app.$rules.removeDuplicates().dropFirst()
            .sink { [weak self] rules in self?.refresh(rules: rules) }
            .store(in: &subscriptions)
        app.$waitingRules.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        // A snippet with the abbreviation of a rule is marked on the rule.
        app.$status.map(\.snippetsRevision).removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        // The apps' names matter to what is shown only while something is searched for.
        app.editor.apps.$catalog.dropFirst()
            .sink { [weak self] _ in
                if self?.query.isEmpty == false { self?.shownRows = nil }
            }
            .store(in: &subscriptions)
        refresh()
    }

    func close() {
        isOpen = false
        subscriptions = []
        rows = []
        combinations = []
        query = ""
        filter = .all
    }

    /// Reads the list again, with macOS's settings as they are now.
    func refresh() {
        refresh(rules: app.rules)
    }

    private func refresh(rules: [Rule]) {
        // Not through `run`: it would publish the rules again and be asked from inside.
        guard isOpen, case .shortcuts(let fresh) = app.engine.execute(.listShortcuts, from: .ui) else { return }
        combinations = Set(rules.compactMap { rule in
            if case .keyboardShortcut = rule.trigger { return rule.id }
            return nil
        })
        if fresh != rows { rows = fresh }
    }

    /// Whether the row's keys are one combination, as printed on keys, and not words.
    func isKeys(_ row: ShortcutRow) -> Bool {
        if case .rule(let id) = row.id { return combinations.contains(id) }
        return true
    }

    func shown(appName: (String) -> String) -> [ShortcutRow] {
        ShortcutSheet.filtered(rows, by: filter, query: query, appName: appName)
    }

    /// What the list shows, with the installed apps' names: worked out once for each change.
    var visible: [ShortcutRow] {
        if let shownRows { return shownRows }
        let catalog = app.editor.apps.catalog
        let made = shown { catalog.displayName(for: $0) }
        shownRows = made
        return made
    }

    /// The bundle IDs the rows name.
    var namedApps: [String] { rows.flatMap { $0.onlyInApps + $0.exceptApps } }

    func showAll() {
        query = ""
        filter = .all
    }

    /// Goes to the section Rules with this rule chosen. A search or a chip there that would hide it is cleared; a draft with
    /// changes stays in the list, as when another rule is chosen there.
    func select(rule id: UUID) {
        app.mainWindow.showRules()
        let editor = app.editor
        if !editor.visibleRows(editor.session.rows).contains(where: { $0.id == id }) { editor.clearFilter() }
        editor.selection = id
    }

    /// Opens System Settings → Keyboard. Nothing is changed by Dexterity.
    func openKeyboardSettings() {
        app.editor.openSystemSettings(.keyboard)
    }
}
