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
                guard let self, status.keyRemapsRevision != self.revisionSeen else { return }
                self.load(revision: status.keyRemapsRevision)
            }
            .store(in: &cancellables)
    }

    /// The sheet opened: read what is there and ask which keyboards are connected.
    func open() {
        notice = nil
        load(revision: app.status.keyRemapsRevision)
        _ = app.run(.refreshKeyboards)
    }

    func refreshKeyboards() {
        _ = app.run(.refreshKeyboards)
    }

    private func load(revision: Int? = nil) {
        guard case .keyRemaps(let state) = app.engine.execute(.listKeyRemaps, from: .ui) else { return }
        revisionSeen = revision ?? app.status.keyRemapsRevision
        // A list the user is still making (it cannot be saved yet) is not replaced by the saved one.
        if KeyRemapList.firstProblem(in: remaps) == nil || remaps.isEmpty { remaps = state.remaps }
        unreadable = state.unreadable
        keyboards = state.keyboards
        moduleRunning = state.moduleRunning
    }

    var problems: [UUID: KeyRemapProblem] { KeyRemapList.problems(in: remaps) }

    // MARK: - Changes

    func add() {
        // The most used one to start from: the key that is least used and most often moved.
        change(remaps + [KeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)])
    }

    func add(_ choice: KeyRemapCatalog.ReadyMade, keyboards target: KeyboardTarget = .all) {
        // A key that already has a switched-on remap on this keyboard is left alone, so the choice never makes a clash.
        var list = remaps
        for remap in choice.remaps(for: target) where KeyRemapList.firstProblem(in: list + [remap]) == nil {
            list.append(remap)
        }
        change(list)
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
            load()
        } else {
            notice = nil
        }
    }

    // MARK: - What the lists show

    /// The keyboards to pick from: every keyboard, the built-in one if there is one, each connected one, and any a remap of
    /// the list names that is not connected now (so a remap never shows a keyboard it is not for).
    func choices(including current: KeyboardTarget) -> [(target: KeyboardTarget, title: String)] {
        var list: [(KeyboardTarget, String)] = [(.all, KeyRemapCatalog.title(of: .all))]
        let connected = keyboards ?? []
        if connected.contains(where: { $0.kind == .builtIn }) {
            list.append((.builtIn, KeyRemapCatalog.title(of: .builtIn)))
        }
        for keyboard in connected where keyboard.kind != .builtIn {
            list.append((keyboard.target, keyboard.title))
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
