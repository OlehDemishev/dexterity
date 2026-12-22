import SwiftUI
import Combine
import DexterityCore

/// The state of Settings → Keyboard → Tap-hold keys and key timing (#106). It only sends commands (ADR-0003): `getKeyPresses` reads
/// what the engine has and what is wrong with it, `saveKeyPresses` writes and applies it (the keyboard module starts again).
final class KeyPressModel: ObservableObject {
    @Published private(set) var settings = KeyPressSettings()
    @Published private(set) var problems: [KeyPressSettings.Problem] = []
    @Published private(set) var moduleRunning = true
    /// Leader sequences that cannot start, and the keys that Hyper, Super, tap-hold keys and layers use (#107).
    @Published private(set) var sequenceProblems: [SequenceProblem] = []
    @Published private(set) var keyHolders: Set<UInt16> = []

    private unowned let app: AppModel
    private var cancellables: Set<AnyCancellable> = []
    private var revisionSeen: Int?

    init(app: AppModel) {
        self.app = app
        // The engine says when the settings or the remaps changed (a save, the file edited outside).
        app.$status
            .sink { [weak self] status in self?.load(revision: status.keyRemapsRevision) }
            .store(in: &cancellables)
    }

    /// The tab opened: read what is there.
    func open() { load(revision: nil) }

    private func load(revision: Int?) {
        guard case .keyPresses(let state) = app.engine.execute(.getKeyPresses, from: .ui) else { return }
        if revision == nil || revision != revisionSeen {
            revisionSeen = revision
            if state.settings != settings { settings = state.settings }
            if state.problems != problems { problems = state.problems }
        }
        // The rules change without the remaps' revision changing: always read.
        if state.sequenceProblems != sequenceProblems { sequenceProblems = state.sequenceProblems }
        if Set(state.keyHolders) != keyHolders { keyHolders = Set(state.keyHolders) }
        if state.moduleRunning != moduleRunning { moduleRunning = state.moduleRunning }
    }

    /// Changes the settings and saves them. What cannot be saved is said in the message line; the list then shows what the engine has.
    func change(_ edit: (inout KeyPressSettings) -> Void) {
        var next = settings
        edit(&next)
        next = next.normalized
        guard next != settings else { return }
        settings = next
        _ = app.run(.saveKeyPresses(settings: next))
        load(revision: nil)
    }

    /// The problem of a key, if it is on and cannot work.
    func problems(of key: String) -> [KeyPressSettings.Problem] { problems.filter { $0.key.lowercased() == key.lowercased() } }
}
