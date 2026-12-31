import AppKit
import Combine
import DexterityCore

/// What the tiles of Overview show that is not already in a model (#180). Read as the section comes on screen and when the engine
/// says something changed, dropped as it goes; nothing polls. It holds names of rules and snippets: shown and forgotten.
final class OverviewModel: ObservableObject {
    struct Trackpad: Equatable {
        /// Gesture rules that are on.
        var rules = 0
        var leftEdge = false
        var rightEdge = false
        /// What the slide along each edge changes, for the sign beside it.
        var leftLevel: SystemLevel?
        var rightLevel: SystemLevel?
    }

    struct Keyboard: Equatable {
        struct Line: Equatable, Identifiable {
            var id: UInt32
            var key: String
            var role: String
        }
        var lines: [Line] = []
        var count = 0
        /// The HID usages of the changed keys, for the drawn keyboard.
        var changed: Set<UInt32> = []
    }

    struct Snippets: Equatable {
        struct Line: Equatable, Identifiable {
            var id: String
            var abbreviation: String
            var name: String
        }
        var lines: [Line] = []
        var count = 0
    }

    enum Part: CaseIterable { case trackpad, keyboard, snippets, shortcuts }

    /// The section is on screen: in a window that is not closed and not minimized.
    @Published private(set) var isOpen = false
    /// It is seen: open, not covered, and Dexterity is in front.
    @Published private(set) var isWatched = false
    @Published private(set) var trackpad = Trackpad()
    @Published private(set) var keyboard: Keyboard?
    @Published private(set) var snippets: Snippets?
    /// Rows of the list of shortcuts that are marked.
    @Published private(set) var conflicts: Int?
    /// The Mac's load as last seen; kept, quieter, while nobody watches.
    @Published private(set) var load: MacLoadState?

    /// What is read, each time it is: for the checks.
    var onRead: ((Set<Part>) -> Void)?

    private unowned let app: AppModel
    private var subscriptions: Set<AnyCancellable> = []
    private var stale: Set<Part> = []
    /// The mode a protection had when its switch here turned it off.
    private var lastProtection: [ProtectedShortcut: QuitProtectionMode] = [:]

    init(app: AppModel) {
        self.app = app
    }

    // MARK: - On screen

    func setOpen(_ open: Bool) {
        // Only the section that is chosen: a view that is on its way out says nothing any more.
        let open = open && app.mainWindow.section == .overview
        guard open != isOpen else { return }
        isOpen = open
        if open {
            subscribe()
            read(Set(Part.allCases))
            app.layoutSettings.load()
            app.menuShortcuts.load()
        } else {
            drop()
        }
    }

    func setWatched(_ watched: Bool) {
        let watched = watched && app.mainWindow.section == .overview
        guard watched != isWatched else { return }
        isWatched = watched
        app.macLoad.setViewer(.overview, watched)
        if watched { take(app.macLoad.state) }
    }

    /// The section was left.
    func leave() {
        setWatched(false)
        setOpen(false)
    }

    private func drop() {
        subscriptions = []
        stale = []
        keyboard = nil
        snippets = nil
        conflicts = nil
        load = nil
    }

    private func subscribe() {
        func on<P: Publisher>(_ publisher: P, _ parts: Set<Part>) where P.Failure == Never {
            publisher.dropFirst().sink { [weak self] _ in self?.mark(parts) }.store(in: &subscriptions)
        }
        on(app.$rules.removeDuplicates(), [.trackpad, .keyboard, .shortcuts])
        on(app.$waitingRules.removeDuplicates(), [.trackpad, .keyboard, .shortcuts])
        on(app.$unreadableRules.removeDuplicates(), [.keyboard])
        on(app.$modules.removeDuplicates(), [.keyboard])
        on(app.$status.map(\.keyRemapsRevision).removeDuplicates(), [.keyboard])
        on(app.$status.map(\.snippetsRevision).removeDuplicates(), [.snippets, .shortcuts])
        // Back from System Settings: macOS's shortcuts may be others now.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.mark([.shortcuts]) }
            .store(in: &subscriptions)
        app.macLoad.$state
            .sink { [weak self] state in
                guard let self else { return }
                if !state.enabled {
                    self.load = nil
                } else if self.isWatched {
                    self.take(state)
                }
            }
            .store(in: &subscriptions)
    }

    private func take(_ state: MacLoadState) {
        guard isOpen, state.enabled, state.snapshot != nil, state != load else { return }
        load = state
    }

    /// One change is announced by several publishers: what it makes stale is read once, after all of them.
    private func mark(_ parts: Set<Part>) {
        let first = stale.isEmpty
        stale.formUnion(parts)
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen, !self.stale.isEmpty else { return }
            let parts = self.stale
            self.stale = []
            self.read(parts)
        }
    }

    private func read(_ parts: Set<Part>) {
        onRead?(parts)
        if parts.contains(.trackpad) { readTrackpad() }
        if parts.contains(.keyboard) { readKeyboard() }
        if parts.contains(.snippets) { readSnippets() }
        if parts.contains(.shortcuts) { readShortcuts() }
    }

    // MARK: - Reading

    private func readTrackpad() {
        let waiting = Set(app.waitingRules.map(\.rule.id))
        var next = Trackpad()
        for rule in app.rules where rule.enabled && !waiting.contains(rule.id) && RuleFilter.kind(of: rule.trigger) == .trackpad {
            next.rules += 1
            if case .trackpadEdgeSlide(let edge) = rule.trigger {
                if edge == .left { next.leftEdge = true } else { next.rightEdge = true }
            }
        }
        // The same rule of an edge as the Trackpad section shows.
        let running = app.rules.filter { !waiting.contains($0.id) }
        next.leftLevel = TrackpadSectionModel.rule(for: .left, in: running)?.followedLevel
        next.rightLevel = TrackpadSectionModel.rule(for: .right, in: running)?.followedLevel
        if next != trackpad { trackpad = next }
    }

    private func readKeyboard() {
        let read = KeyRoleSources.read(from: app.engine)
        var sources = read.sources
        // Only a rule on a key or on a modifier alone can give a key its role: with thousands of rules, the others are not asked
        // for every key of the keyboard.
        sources.rules = sources.rules.filter { rule in
            if case .keyboardShortcut(let combo) = rule.trigger { return combo.modifiers.isEmpty }
            return RuleFilter.kind(of: rule.trigger) == .keyboard
        }
        let changed = KeyRoles.changedKeys(in: sources)
        let lines = changed.prefix(3).map { entry in
            Keyboard.Line(id: entry.usage, key: KeyNames.name(of: entry.usage),
                          role: Self.roleText(entry.usage, entry.reading, sources, running: read.running ?? true))
        }
        let next = Keyboard(lines: Array(lines), count: changed.count, changed: Set(changed.map(\.usage)))
        if next != keyboard { keyboard = next }
    }

    /// In the words of the page Keys; Hyper and Super are named, which that page says are set up elsewhere.
    private static func roleText(_ usage: UInt32, _ reading: KeyReading, _ sources: KeyRoleSources, running: Bool) -> String {
        if usage == HIDKeyRemap.capsLock, running, KeyRoles.capsLockDoesNothing(in: sources) {
            return String(localized: "Runs nothing now", comment: "Keyboard section: the role of Caps Lock when it is changed but nothing runs on it.")
        }
        guard case .elsewhere(.hyperSuper, _, _) = reading else { return keyRoleText(reading) }
        let hyper = sources.hyperSuper.hyper
        guard hyper.enabled, hyper.key.usage == usage || hyper.key.eventCode == KeyNames.code(of: usage) else { return "Super" }
        guard hyper.tap == .escape else { return "Hyper" }
        return String(localized: "Hyper, Escape when pressed alone", comment: "Overview, Keyboard tile: the role of the Hyper key. Hyper is a name; Escape is the key.")
    }

    private func readSnippets() {
        guard case .snippets(let list) = app.engine.execute(.listSnippets, from: .ui) else { return }
        let waiting = Set(list.waiting.map(\.snippet.id))
        var lines: [Snippets.Line] = []
        for snippet in list.snippets where snippet.enabled && !snippet.abbreviation.isEmpty && !waiting.contains(snippet.id) {
            lines.append(Snippets.Line(id: snippet.id, abbreviation: VisibleText.make(snippet.abbreviation).text,
                                       name: VisibleText.make(snippet.name).text))
            if lines.count == 3 { break }
        }
        let next = Snippets(lines: lines, count: list.snippets.count)
        if next != snippets { snippets = next }
    }

    private func readShortcuts() {
        guard case .shortcuts(let rows) = app.engine.execute(.listShortcuts, from: .ui) else { return }
        // Counted and forgotten: no copy of the rows is kept.
        let next = rows.reduce(0) { $0 + ($1.conflicts.isEmpty ? 0 : 1) }
        if next != conflicts { conflicts = next }
    }

    // MARK: - Switches

    /// The switch of a tile: the module's own, through its model where it has one.
    func setEnabled(_ tile: OverviewTile, _ enabled: Bool) {
        switch tile {
        case .layouts: app.layoutSettings.setEnabled(enabled)
        case .menuShortcuts: app.menuShortcuts.setEnabled(enabled)
        case .keepAwake: app.keepAwake.setEnabled(enabled)
        case .macLoad: app.macLoad.setEnabled(enabled)
        case .fans: app.fans.setEnabled(enabled)
        case .quickActions: app.quickActions.setEnabled(enabled)
        default:
            guard let id = tile.moduleID else { return }
            app.run(.setModuleEnabled(moduleID: id, enabled: enabled))
        }
    }

    enum ProtectedShortcut { case quit, close }

    func protectionMode(_ shortcut: ProtectedShortcut) -> QuitProtectionMode {
        let settings = app.quitProtection.settings
        return shortcut == .quit ? settings.quit : settings.close
    }

    /// On: the way it was before it was switched off here, else holding.
    func setProtection(_ shortcut: ProtectedShortcut, _ on: Bool) {
        let now = protectionMode(shortcut)
        if !on, now != .off { lastProtection[shortcut] = now }
        let mode = on ? (lastProtection[shortcut] ?? .hold) : .off
        app.quitProtection.change { settings in
            if shortcut == .quit { settings.quit = mode } else { settings.close = mode }
        }
        objectWillChange.send()
    }
}
