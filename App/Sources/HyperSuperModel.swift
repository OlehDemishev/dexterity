import SwiftUI
import Combine
import DexterityCore

/// The state of Settings → Keyboard → Hyper and Super (#105). It only sends commands (ADR-0003): `getHyperSuper` reads what the
/// engine has and what is wrong with it, `saveHyperSuper` writes and applies it (the keyboard module starts again).
final class HyperSuperModel: ObservableObject {
    @Published private(set) var settings = HyperSuperSettings()
    @Published private(set) var problems: [HyperSuperProblem] = []
    @Published private(set) var moduleRunning = true

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var revisionSeen: Int?

    init(app: AppModel) {
        self.app = app
        // The engine says when the remaps or the settings changed (a save, the file edited outside).
        app.$status
            .sink { [weak self] status in self?.load(revision: status.keyRemapsRevision) }
            .store(in: &cancellables)
    }

    /// The tab opened: read what is there.
    func open() { load(revision: nil) }

    private func load(revision: Int?) {
        guard case .hyperSuper(let state) = app.engine.execute(.getHyperSuper, from: .ui) else { return }
        // The settings are read again only when something changed; the module's state follows every status.
        if revision == nil || revision != revisionSeen {
            revisionSeen = revision
            if state.settings != settings { settings = state.settings }
            if state.problems != problems { problems = state.problems }
        }
        if state.moduleRunning != moduleRunning { moduleRunning = state.moduleRunning }
    }

    /// Changes the settings and saves them. What cannot be saved is said in the message line; the list then shows what the
    /// engine has.
    func change(_ edit: (inout HyperSuperSettings) -> Void) {
        var next = settings
        edit(&next)
        next = next.normalized
        guard next != settings else { return }
        settings = next
        _ = app.run(.saveHyperSuper(settings: next))
        load(revision: nil)
    }

    /// The problem of one of them, if it is on and cannot work.
    func problems(of role: HyperSuperRole) -> [HyperSuperProblem] { problems.filter { $0.role == role } }
}
