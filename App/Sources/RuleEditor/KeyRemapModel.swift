import SwiftUI
import Combine
import DexterityCore

/// The state of the Key Remaps sheet (#103): the user's remaps, the keyboards connected now, and what is wrong. It only sends
/// commands (ADR-0003): `saveKeyRemaps` writes and applies, `refreshKeyboards` reads the keyboards. A list that cannot be
/// saved yet (a key that becomes itself) stays here, shown with why, and is not sent.
final class KeyRemapModel: ObservableObject {
    @Published private(set) var remaps: [KeyRemap] = []
    /// Entries in the settings that cannot be read: kept as they are, not used.
    @Published private(set) var unreadable = 0
    /// The keyboards connected, as hidutil listed them last; nil until it has.
    @Published private(set) var keyboards: [KeyboardChoice]?
    @Published private(set) var moduleRunning = true
    /// What went wrong with the last save, in words; nil when nothing did.
    @Published private(set) var notice: String?

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var revisionSeen: Int?

    init(app: AppModel) {
        self.app = app
        // The engine says when the remaps or the keyboards changed (a save, a refresh, the file edited outside).
        app.$status
            .sink { [weak self] status in
                // Every status: whether the keyboard module runs changes with it too (switched off, Accessibility granted),
                // not only with the remaps.
                self?.load(revision: status.keyRemapsRevision)
            }
            .store(in: &cancellables)
    }

    /// The sheet opened: read what is there and ask which keyboards are connected.
    func open() {
        notice = nil
        load(revision: app.status.keyRemapsRevision, reopened: true)
        _ = app.run(.refreshKeyboards)
    }

    func refreshKeyboards() {
        _ = app.run(.refreshKeyboards)
    }

    private func load(revision: Int? = nil, reopened: Bool = false) {
        guard case .keyRemaps(let state) = app.engine.execute(.listKeyRemaps, from: .ui) else { return }
        let revision = revision ?? app.status.keyRemapsRevision
        // The remaps are read again only when they changed (or the sheet was opened); the rest follows every status.
        if reopened || revision != revisionSeen {
            revisionSeen = revision
            let shown = KeyRemapList.shown(draft: remaps, saved: state.remaps, reopened: reopened)
            if shown != remaps { remaps = shown }
        }
        if state.unreadable != unreadable { unreadable = state.unreadable }
        if state.keyboards != keyboards { keyboards = state.keyboards }
        if state.moduleRunning != moduleRunning { moduleRunning = state.moduleRunning }
    }

    /// The list is as long as Dexterity uses: nothing more can be added.
    var limitReached: Bool { remaps.count >= KeyRemap.maxCount }
    /// Said on the sheet when the list is longer than Dexterity uses (a file made by hand): nothing is saved until it is shorter.
    var listProblem: KeyRemapProblem? { remaps.count > KeyRemap.maxCount ? .tooMany : nil }

    var problems: [UUID: KeyRemapProblem] { KeyRemapList.problems(in: remaps) }

    // MARK: - Changes

    func add() {
        guard !limitReached else { return }
        // The most used one to start from: the key that is least used and most often moved.
        change(remaps + [KeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)])
    }

    func add(_ choice: KeyRemapCatalog.ReadyMade, keyboards target: KeyboardTarget = .all) {
        // As a whole or not at all: a swap with only one of its two remaps would be wrong.
        switch choice.adding(to: remaps, keyboards: target) {
        case .success(let list):
            change(list)
        case .failure(let problem):
            notice = problem.message
        }
    }

    func delete(_ id: UUID) {
        change(remaps.filter { $0.id != id })
    }

    func update(_ remap: KeyRemap) {
        guard let index = remaps.firstIndex(where: { $0.id == remap.id }) else { return }
        var list = remaps
        list[index] = remap
        change(list)
    }

    private func change(_ list: [KeyRemap]) {
        remaps = list
        guard KeyRemapList.firstProblem(in: list) == nil else { return }
        let result = app.run(.saveKeyRemaps(remaps: list))
        if case .failed(let text) = result {
            // Said here, in the sheet, not in the message line of a window behind it.
            app.message = nil
            notice = text
            // Shows what the engine has now, even when the file's remaps did not change (the notice says so).
            load(reopened: true)
        } else {
            notice = nil
        }
    }

    // MARK: - What the lists show

    /// The keyboards to pick from: every keyboard, the built-in one if there is one, each connected one, and any a remap of
    /// the list names that is not connected now (so a remap never shows a keyboard it is not for).
    func choices(including current: KeyboardTarget) -> [(target: KeyboardTarget, title: String)] {
        var list: [(KeyboardTarget, String)] = [(.all, KeyRemapCatalog.title(of: .all))]
        func add(_ target: KeyboardTarget, _ title: String) {
            if !list.contains(where: { $0.0 == target }) { list.append((target, title)) }
        }
        let connected = keyboards ?? []
        if connected.contains(where: { $0.kind == .builtIn }) {
            add(.builtIn, KeyRemapCatalog.title(of: .builtIn))
        }
        for keyboard in connected where keyboard.kind != .builtIn {
            add(keyboard.target, keyboard.title)
        }
        if !list.contains(where: { $0.0 == current }) {
            let title = KeyRemapCatalog.title(of: current)
            list.append((current, String(localized: "\(title) (not connected)", comment: "Key remaps: a keyboard a remap is for that is not connected now. The value is the keyboard, such as “USB keyboard 046D:C33C”.")))
        }
        return list
    }

    /// The keys a picker offers: the catalogue, and the key the remap has if that is not in it.
    func keys(including current: UInt32) -> [UInt32] {
        KeyRemapCatalog.isOffered(current) ? KeyRemapCatalog.keys : KeyRemapCatalog.keys + [current]
    }
}
